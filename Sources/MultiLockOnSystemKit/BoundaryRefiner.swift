import Foundation

/// Output of a binary-search boundary refinement pass.
public struct BoundarySearchResult: Equatable, Sendable {
    public var timestampMs: Int
    public var probeCount: Int

    public init(timestampMs: Int, probeCount: Int) {
        self.timestampMs = timestampMs
        self.probeCount = probeCount
    }
}

/// Binary-search boundary solver that narrows a coarse Stage 1 transition (`±250 ms` at `4 fps`)
/// down to exact single-frame millisecond precision in `≤ 4` probes per boundary.
public enum BoundaryRefiner: Sendable {
    /// Finds the exact earliest video frame (`timestampMs`) where the cue is present,
    /// given a coarse bracket `[lowMs (absent), highMs (present)]`.
    public static func refineStart(
        lowMs: Int,
        highMs: Int,
        fps: Double,
        maxProbes: Int = 4,
        isCuePresentAt: (Int) async -> Bool
    ) async -> BoundarySearchResult {
        let safeFPS = FFmpegFrameCommand.sanitizedFPS(fps)
        let clampedLowMs = max(0, min(lowMs, highMs))
        let clampedHighMs = max(clampedLowMs, highMs)

        var lowFrame = frameIndex(forMs: clampedLowMs, fps: safeFPS)
        var highFrame = frameIndex(forMs: clampedHighMs, fps: safeFPS)
        guard highFrame - lowFrame > 1 else {
            return BoundarySearchResult(timestampMs: ms(forFrame: highFrame, fps: safeFPS), probeCount: 0)
        }

        var probes = 0
        while highFrame - lowFrame > 1 && probes < maxProbes {
            let mid = (lowFrame + highFrame) / 2
            let midMs = ms(forFrame: mid, fps: safeFPS)
            probes += 1
            if await isCuePresentAt(midMs) {
                highFrame = mid
            } else {
                lowFrame = mid
            }
        }

        return BoundarySearchResult(
            timestampMs: ms(forFrame: highFrame, fps: safeFPS),
            probeCount: probes
        )
    }

    /// Finds the exact earliest video frame (`timestampMs`) where the cue has disappeared or changed,
    /// given a coarse bracket `[lowMs (present), highMs (absent or changed)]`.
    public static func refineEnd(
        lowMs: Int,
        highMs: Int,
        fps: Double,
        maxProbes: Int = 4,
        isCuePresentAt: (Int) async -> Bool
    ) async -> BoundarySearchResult {
        let safeFPS = FFmpegFrameCommand.sanitizedFPS(fps)
        let clampedLowMs = max(0, min(lowMs, highMs))
        let clampedHighMs = max(clampedLowMs, highMs)

        var lowFrame = frameIndex(forMs: clampedLowMs, fps: safeFPS)
        var highFrame = frameIndex(forMs: clampedHighMs, fps: safeFPS)
        guard highFrame - lowFrame > 1 else {
            return BoundarySearchResult(timestampMs: ms(forFrame: highFrame, fps: safeFPS), probeCount: 0)
        }

        var probes = 0
        while highFrame - lowFrame > 1 && probes < maxProbes {
            let mid = (lowFrame + highFrame) / 2
            let midMs = ms(forFrame: mid, fps: safeFPS)
            probes += 1
            if await isCuePresentAt(midMs) {
                lowFrame = mid
            } else {
                highFrame = mid
            }
        }

        return BoundarySearchResult(
            timestampMs: ms(forFrame: highFrame, fps: safeFPS),
            probeCount: probes
        )
    }

    public static func frameIndex(forMs ms: Int, fps: Double) -> Int {
        let safeFPS = FFmpegFrameCommand.sanitizedFPS(fps)
        return Int(((Double(max(0, ms)) / 1000.0) * safeFPS).rounded())
    }

    public static func ms(forFrame frame: Int, fps: Double) -> Int {
        let safeFPS = FFmpegFrameCommand.sanitizedFPS(fps)
        return Int(((Double(max(0, frame)) / safeFPS) * 1000.0).rounded())
    }
}
