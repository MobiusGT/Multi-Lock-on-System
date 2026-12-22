import CoreGraphics
import Foundation

/// Fast 64-bit perceptual difference hash (`dHash`) for cropped subtitle frames.
public enum PerceptualHash: Sendable {
    /// Computes a 64-bit horizontal-gradient `dHash` by downsampling `image` to 9×8 grayscale.
    public static func computeDHash(from image: CGImage) -> UInt64 {
        let width = 9
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return 0
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var hash: UInt64 = 0
        var bitIndex = 0
        for row in 0..<height {
            let rowOffset = row * width
            for col in 0..<(width - 1) {
                if pixels[rowOffset + col] > pixels[rowOffset + col + 1] {
                    hash |= (UInt64(1) << UInt64(bitIndex))
                }
                bitIndex += 1
            }
        }
        return hash
    }

    /// Returns normalized Hamming similarity in `0.0...1.0` between two 64-bit perceptual hashes.
    public static func similarity(_ lhs: UInt64, _ rhs: UInt64) -> Double {
        let distance = (lhs ^ rhs).nonzeroBitCount
        return 1.0 - (Double(distance) / 64.0)
    }
}

/// One sampled frame evaluated during Stage 1 scanning.
public struct Stage1FrameSample: Equatable, Sendable {
    public var frameIndex: Int
    public var timestampMs: Int
    public var zone: ZoneKind
    public var rawText: String
    public var confidence: Double
    public var dHash: UInt64
    public var clippedEdges: Set<CropEdge>
    /// Where the text is, relative to the Crop Zone.
    public var textBoxes: [NormalizedTextBox]

    public init(
        frameIndex: Int,
        timestampMs: Int,
        zone: ZoneKind = .bottom,
        rawText: String,
        confidence: Double = 1.0,
        dHash: UInt64 = 0,
        clippedEdges: Set<CropEdge> = [],
        textBoxes: [NormalizedTextBox] = []
    ) {
        self.frameIndex = frameIndex
        self.timestampMs = timestampMs
        self.zone = zone
        self.rawText = rawText
        self.confidence = confidence
        self.dHash = dHash
        self.clippedEdges = clippedEdges
        self.textBoxes = textBoxes
    }
}

/// A clustered Stage 1 subtitle cue before/after boundary refinement.
public struct ClusteredCue: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var zone: ZoneKind
    public var startMs: Int
    public var endMs: Int
    /// Coarse bracket timestamp immediately before `startMs` where this cue was NOT present
    /// (used by S-015 binary-search start boundary refinement).
    public var startBracketLowMs: Int
    /// Coarse bracket timestamp immediately after `endMs` where this cue disappeared or changed
    /// (used by S-015 binary-search end boundary refinement).
    public var endBracketHighMs: Int
    public var representativeText: String
    public var confidence: Double
    public var sampleTimestampsMs: [Int]
    public var clippedEdges: Set<CropEdge>
    /// Every sampled frame that showed this cue.
    public var readings: [Stage1FrameSample]
    /// True once `SubtitleTimingRefiner` found the exact first and last frame.
    public var hasExactTimes = false
    /// When the complete text shows, for a cue combined from parts of it.
    public var completeTextMs: Range<Int>?

    public var isEdgeClipped: Bool { !clippedEdges.isEmpty }

    public init(
        id: UUID = UUID(),
        zone: ZoneKind = .bottom,
        startMs: Int,
        endMs: Int,
        startBracketLowMs: Int,
        endBracketHighMs: Int,
        representativeText: String,
        confidence: Double,
        sampleTimestampsMs: [Int],
        clippedEdges: Set<CropEdge> = [],
        readings: [Stage1FrameSample] = []
    ) {
        self.id = id
        self.zone = zone
        self.startMs = startMs
        self.endMs = endMs
        self.startBracketLowMs = startBracketLowMs
        self.endBracketHighMs = endBracketHighMs
        self.representativeText = representativeText
        self.confidence = confidence
        self.sampleTimestampsMs = sampleTimestampsMs
        self.clippedEdges = clippedEdges
        self.readings = readings
    }
}

/// Groups consecutive Stage 1 frame samples into subtitle cues using normalized text similarity
/// combined with 64-bit perceptual hash similarity, splitting cleanly on subtitle transitions.
public enum CueClusterer: Sendable {
    /// Normalizes OCR text for similarity comparison without destroying original display text.
    public static func normalizeForComparison(_ text: String) -> String {
        let folded = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\n", with: " ")
        var scalars: [UnicodeScalar] = []
        var prevSpace = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !prevSpace {
                    scalars.append(" ")
                    prevSpace = true
                }
            } else if CharacterSet.alphanumerics.contains(scalar)
                || scalar.value >= 0x3000 // Preserve CJK / Japanese / Korean characters
            {
                scalars.append(scalar)
                prevSpace = false
            }
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }

    /// Normalized Levenshtein edit similarity in `0.0...1.0`.
    public static func textSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(normalizeForComparison(lhs))
        let b = Array(normalizeForComparison(rhs))
        if a.isEmpty && b.isEmpty { return 1.0 }
        if a.isEmpty || b.isEmpty { return 0.0 }
        if a == b { return 1.0 }

        let m = a.count
        let n = b.count
        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            let ai = a[i - 1]
            for j in 1...n {
                let cost = (ai == b[j - 1]) ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }

        let distance = prev[n]
        let maxLen = max(m, n)
        return max(0.0, 1.0 - (Double(distance) / Double(maxLen)))
    }

    /// Clusters chronologically ordered frame samples for one Zone into distinct subtitle cues.
    /// - Parameters:
    ///   - samples: Chronological samples (including empty frames so brackets stay exact).
    ///   - similarityThreshold: Normalized text similarity threshold (`0.0...1.0`, default `0.85`).
    ///   - maxMergeGapMs: Maximum silence/drop gap to bridge identical cues (default `500 ms`).
    ///   - stepIntervalMs: Nominal time step between scanned frames (e.g. `250 ms` at `4 fps`).
    ///   - minDurationMs: Optional minimum duration filter for single-frame OCR blips (`0` keeps all).
    ///   - splitsOnAnyChange: Starts a new cue whenever the wording changes at all. `SubtitleTimingRefiner` then
    ///     looks at the strokes and joins the readings that belong to one subtitle.
    public static func cluster(
        samples: [Stage1FrameSample],
        similarityThreshold: Double = 0.85,
        maxMergeGapMs: Int = 500,
        stepIntervalMs: Int = 250,
        minDurationMs: Int = 0,
        splitsOnAnyChange: Bool = false
    ) -> [ClusteredCue] {
        guard !samples.isEmpty else { return [] }
        let ordered = samples.sorted { $0.timestampMs < $1.timestampMs }
        let safeThreshold = min(max(0.4, similarityThreshold), 1.0)
        let safeStep = max(1, stepIntervalMs)

        struct OpenCluster {
            var zone: ZoneKind
            var startBracketLowMs: Int
            var samples: [Stage1FrameSample]
            var lastHash: UInt64
            var representativeText: String
            var bestScore: Double
            var clippedEdges: Set<CropEdge>
            var firstEmptyAfterLastMs: Int?
            var lastEmptyAfterLastMs: Int?
        }

        var finished: [ClusteredCue] = []
        var current: OpenCluster? = nil
        var lastNonMatchingTimestampMs: Int = max(0, ordered[0].timestampMs - safeStep)

        func finalize(_ cluster: OpenCluster, endBracketHighMs: Int) {
            guard let first = cluster.samples.first, let last = cluster.samples.last else { return }
            let startMs = first.timestampMs
            let endMs = max(last.timestampMs + safeStep / 2, startMs + safeStep / 2)
            let clampedHigh = max(endMs, endBracketHighMs)
            if minDurationMs > 0, (endMs - startMs) < minDurationMs {
                return
            }
            let avgConf = cluster.samples.map(\.confidence).reduce(0, +) / Double(cluster.samples.count)
            finished.append(
                ClusteredCue(
                    zone: cluster.zone,
                    startMs: startMs,
                    endMs: endMs,
                    startBracketLowMs: max(0, min(startMs, cluster.startBracketLowMs)),
                    endBracketHighMs: clampedHigh,
                    representativeText: cluster.representativeText,
                    confidence: avgConf,
                    sampleTimestampsMs: cluster.samples.map(\.timestampMs),
                    clippedEdges: cluster.clippedEdges,
                    readings: cluster.samples
                )
            )
        }

        for sample in ordered {
            let trimmed = sample.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            let isEmpty = normalizeForComparison(trimmed).isEmpty

            if isEmpty {
                if var open = current {
                    if open.firstEmptyAfterLastMs == nil {
                        open.firstEmptyAfterLastMs = sample.timestampMs
                    }
                    open.lastEmptyAfterLastMs = sample.timestampMs
                    let gap = sample.timestampMs - (open.samples.last?.timestampMs ?? sample.timestampMs)
                    if gap > maxMergeGapMs {
                        finalize(open, endBracketHighMs: open.firstEmptyAfterLastMs ?? sample.timestampMs)
                        current = nil
                    } else {
                        current = open
                    }
                }
                if current == nil {
                    lastNonMatchingTimestampMs = sample.timestampMs
                }
                continue
            }

            if var open = current {
                let lastTimestamp = open.samples.last?.timestampMs ?? sample.timestampMs
                let gapMs = sample.timestampMs - lastTimestamp
                let textSim = textSimilarity(open.representativeText, trimmed)
                let hashSim = (open.lastHash != 0 && sample.dHash != 0)
                    ? PerceptualHash.similarity(open.lastHash, sample.dHash)
                    : 0.0

                let isSameCue = gapMs <= maxMergeGapMs
                    && (splitsOnAnyChange ? textSim == 1 : textSim >= safeThreshold || (hashSim >= 0.88 && textSim >= 0.60))

                if isSameCue {
                    open.samples.append(sample)
                    open.lastHash = sample.dHash
                    open.clippedEdges.formUnion(sample.clippedEdges)
                    open.firstEmptyAfterLastMs = nil
                    open.lastEmptyAfterLastMs = nil
                    // Prefer the longest clean high-confidence text as representative OCR text.
                    let score = sample.confidence * Double(trimmed.count)
                    if score > open.bestScore {
                        open.bestScore = score
                        open.representativeText = trimmed
                    }
                    current = open
                } else {
                    // Clean split on direct subtitle transition!
                    finalize(open, endBracketHighMs: open.firstEmptyAfterLastMs ?? sample.timestampMs)
                    current = OpenCluster(
                        zone: sample.zone,
                        startBracketLowMs: open.lastEmptyAfterLastMs ?? lastTimestamp,
                        samples: [sample],
                        lastHash: sample.dHash,
                        representativeText: trimmed,
                        bestScore: sample.confidence * Double(trimmed.count),
                        clippedEdges: sample.clippedEdges,
                        firstEmptyAfterLastMs: nil,
                        lastEmptyAfterLastMs: nil
                    )
                }
            } else {
                current = OpenCluster(
                    zone: sample.zone,
                    startBracketLowMs: lastNonMatchingTimestampMs,
                    samples: [sample],
                    lastHash: sample.dHash,
                    representativeText: trimmed,
                    bestScore: sample.confidence * Double(trimmed.count),
                    clippedEdges: sample.clippedEdges,
                    firstEmptyAfterLastMs: nil,
                    lastEmptyAfterLastMs: nil
                )
            }
        }

        if let open = current {
            let lastTs = open.samples.last?.timestampMs ?? 0
            finalize(open, endBracketHighMs: open.firstEmptyAfterLastMs ?? (lastTs + safeStep))
        }

        return finished
    }
}
