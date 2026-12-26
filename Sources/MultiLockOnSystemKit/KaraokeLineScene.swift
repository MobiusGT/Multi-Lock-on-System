import CoreGraphics
import Foundation

// MARK: - 20e One scene behind a whole line

/// What stands behind a whole line while it is sung. It is drawn once for a line, however many texts and singers it has, and its parts
/// know when each syllable is sung.
public struct KaraokeLineScene: Codable, Equatable, Hashable, Sendable {
    public static let intensityRange = 0.25...1.5
    public static let densityRange = 0.25...1.5

    public var kind: KaraokeLineSceneKind
    /// How strong its colors are.
    public var intensity: Double
    /// How many props it has, of the usual number.
    public var density: Double
    /// Whether a scene that has some also draws accents around the edge of the picture. They are above the text and never over it.
    public var foregroundEnabled: Bool
    /// The most events that it takes from those of its line.
    public var eventBudget: Int

    public init(
        _ kind: KaraokeLineSceneKind, intensity: Double = 1, density: Double = 1, foregroundEnabled: Bool = false, eventBudget: Int = KaraokeEventBudget.defaultSceneBudget
    ) {
        (self.kind, self.intensity, self.density, self.foregroundEnabled, self.eventBudget) = (kind, intensity, density, foregroundEnabled, eventBudget)
        self = safe
    }

    var drawsForeground: Bool { foregroundEnabled && kind.hasForeground }

    /// Also for values from a file that someone edited.
    var safe: Self {
        func clamped(_ value: Double, _ range: ClosedRange<Double>) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 1 }
        var copy = self
        (copy.intensity, copy.density) = (clamped(intensity, Self.intensityRange), clamped(density, Self.densityRange))
        copy.eventBudget = min(max(eventBudget, KaraokeEventBudget.sceneBudgetRange.lowerBound), KaraokeEventBudget.sceneBudgetRange.upperBound)
        return copy
    }

    /// A scene that this version does not know is an error, and the animation then has none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? 1 }
        self.init(
            try c.decode(KaraokeLineSceneKind.self, forKey: .kind), intensity: number(.intensity), density: number(.density),
            foregroundEnabled: (try? c.decodeIfPresent(Bool.self, forKey: .foregroundEnabled)) ?? false,
            eventBudget: (try? c.decodeIfPresent(Int.self, forKey: .eventBudget)) ?? KaraokeEventBudget.defaultSceneBudget
        )
    }
}

extension KaraokeAnimation {
    /// Another scene keeps the strength, the props and the accents that were chosen for the one before.
    public mutating func setScene(_ kind: KaraokeLineSceneKind?) {
        guard let kind else { return scene = nil }
        if scene == nil { scene = KaraokeLineScene(kind) } else { scene?.kind = kind }
    }
}

extension KaraokeEventBudget {
    /// 20e: what a scene may take of the events of its line, unless it says so itself. With it, a usual line stays far below the warning.
    public static let defaultSceneBudget = 300
    public static let sceneBudgetRange = 20...1_500

    /// What a scene may draw beside everything else of its line. The rest of the line is never made smaller for it.
    static func sceneRoom(_ scene: KaraokeLineScene, beside events: Int, limit: Int = hardEventCeiling) -> Int { min(scene.eventBudget, max(0, limit - events)) }
}

// MARK: - Scenes of lines that share the screen

/// What the scene of a line does where the line before or after it is on screen too, such as in a handoff. At every moment, the scenes
/// of two lines together have no more events than one of them has alone.
struct KaraokeScenePlan: Equatable, Hashable, Sendable {
    enum Edge: Equatable, Hashable, Sendable {
        /// The scene fades by itself.
        case alone
        /// The other scene is there for this long too. One fades out while the other fades in, each with half of its parts.
        case crossfade(ms: Int)
        /// The other line has the very same scene. One takes over from the other this far from the edge, without a fade.
        case seam(ms: Int)
    }

    /// A line on screen.
    struct Span {
        /// When it is sung.
        var sungMs: Range<Int>
        /// With what a choreography adds to that.
        var shownMs: Range<Int>
        var staged: KaraokeStagedScene?

        init(sungMs: Range<Int>, shownMs: Range<Int>, staged: KaraokeStagedScene?) { (self.sungMs, self.shownMs, self.staged) = (sungMs, shownMs, staged) }
        init(sungMs: Range<Int>, shownMs: Range<Int>, scene: KaraokeLineScene?) { self.init(sungMs: sungMs, shownMs: shownMs, staged: KaraokeStagedScene(scene: scene)) }
    }

    static let alone = Self()

    /// False when another line of the same moment has the stage already, such as Japanese above its Romaji.
    var isDrawn = true
    var before = Edge.alone
    var after = Edge.alone

    /// 20n: a shorter rest of a paired line than the longest fade of a scene is not worth a second one.
    static let leastTailMs = 320

    /// There is one stage on screen, wherever the lines are. A line that is there only while another one is keeps to the scene of that.
    static func plans(_ spans: [Span]) -> [Self] {
        var plans = spans.map { _ in Self.alone }, last: Int?
        for place in spans.indices.sorted(by: { (spans[$0].shownMs.lowerBound, $0) < (spans[$1].shownMs.lowerBound, $1) }) {
            guard let scene = spans[place].staged else { continue }
            let own = spans[place].shownMs
            if let before = last, let other = spans[before].staged, spans[before].shownMs.upperBound >= own.lowerBound {
                let end = spans[before].shownMs.upperBound, shared = end - own.lowerBound
                let pairs = isPaired(spans[before], spans[place])
                if own.upperBound <= end || pairs && own.upperBound - end < leastTailMs {
                    plans[place].isDrawn = false
                    continue
                }
                if pairs {
                    // 20n: the one that is there longer takes over at the end of the other one, or the rest of it would have no scene.
                    (plans[before].after, plans[place].before) = (.seam(ms: 0), .seam(ms: shared))
                    last = place
                    continue
                }
                if scene == other {
                    let first = shared / 20 * 10
                    (plans[before].after, plans[place].before) = (.seam(ms: shared - first), .seam(ms: first))
                } else if shared > 0 {
                    (plans[before].after, plans[place].before) = (.crossfade(ms: shared), .crossfade(ms: shared))
                }
            }
            last = place
        }
        return plans
    }

    private static func isPaired(_ one: Span, _ other: Span) -> Bool {
        KaraokeLinePlace.isPaired(.init(startMs: one.sungMs.lowerBound, endMs: one.sungMs.upperBound), .init(startMs: other.sungMs.lowerBound, endMs: other.sungMs.upperBound))
    }
}
