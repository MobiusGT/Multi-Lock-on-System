import Accelerate
import Foundation

// MARK: - 21n (S-178) Audio-First Fine Alignment & Section Matching

/// Whether a song match carries sub-frame sample-level alignment (`<= 10 ms`) or coarse/approximate timing.
public enum ShowSongMatchPrecision: String, Codable, Equatable, Hashable, Sendable {
    case exact
    case approximate

    public var label: String {
        switch self {
        case .exact: "Exact"
        case .approximate: "Approximate"
        }
    }
}

/// Compact bandlimited 8 kHz `Int8`-quantized anchor snippets distributed across a song's sections
/// for second-pass sample-level cross-correlation (`<= 10 ms` target).
public struct ShowSongFineAudioReference: Codable, Hashable, Sendable {
    public static let currentVersion = 1
    /// 8 kHz (2× anti-alias decimated from 16 kHz) gives 0.125 ms sample resolution while keeping payloads compact.
    public static let referenceSampleRate = 8_000
    /// Target anchor snippet duration per section (1.0 s = 8,000 Int8 bytes = 8 KB).
    public static let defaultAnchorDurationMs = 1_000
    public static let minAnchorDurationMs = 400

    public struct Anchor: Codable, Hashable, Sendable {
        public var sectionIndex: Int
        public var sectionStartMs: Int
        public var sectionEndMs: Int
        /// Exact sample offset from signature start `0` at `referenceSampleRate`.
        public var offsetSamples: Int
        public var sampleCount: Int
        /// Dequantization scale: `Float(Int8) * scale`.
        public var scale: Float
        public var quantizedSamples: Data

        public init(
            sectionIndex: Int,
            sectionStartMs: Int,
            sectionEndMs: Int,
            offsetSamples: Int,
            sampleCount: Int,
            scale: Float,
            quantizedSamples: Data
        ) {
            self.sectionIndex = sectionIndex
            self.sectionStartMs = sectionStartMs
            self.sectionEndMs = sectionEndMs
            self.offsetSamples = offsetSamples
            self.sampleCount = sampleCount
            self.scale = scale
            self.quantizedSamples = quantizedSamples
        }

        public func decodedSamples() -> [Float] {
            quantizedSamples.map { Float(Int8(bitPattern: $0)) * scale }
        }
    }

    public var version: Int
    public var sampleRate: Int
    public var durationMs: Int
    public var anchors: [Anchor]

    public init(
        version: Int = ShowSongFineAudioReference.currentVersion,
        sampleRate: Int = ShowSongFineAudioReference.referenceSampleRate,
        durationMs: Int,
        anchors: [Anchor]
    ) {
        self.version = version
        self.sampleRate = sampleRate
        self.durationMs = durationMs
        self.anchors = anchors
    }
}

/// One matched section of a saved song inside an episode's audio.
public struct ShowSongMatchedSection: Codable, Equatable, Hashable, Sendable {
    public var sectionIndex: Int
    /// Section boundaries inside the saved song's audio signature (ms).
    public var sectionStartMs: Int
    public var sectionEndMs: Int
    /// Where this section plays in the target episode (ms).
    public var episodeStartMs: Int
    public var episodeEndMs: Int
    /// Implied audio origin for lines in this section (`episodeStartMs - sectionStartMs`).
    public var originMs: Int
    public var coarseConfidence: Double
    public var fineConfidence: Double?
    public var precision: ShowSongMatchPrecision

    public init(
        sectionIndex: Int,
        sectionStartMs: Int,
        sectionEndMs: Int,
        episodeStartMs: Int,
        episodeEndMs: Int,
        originMs: Int,
        coarseConfidence: Double,
        fineConfidence: Double?,
        precision: ShowSongMatchPrecision
    ) {
        self.sectionIndex = sectionIndex
        self.sectionStartMs = sectionStartMs
        self.sectionEndMs = sectionEndMs
        self.episodeStartMs = episodeStartMs
        self.episodeEndMs = episodeEndMs
        self.originMs = originMs
        self.coarseConfidence = coarseConfidence
        self.fineConfidence = fineConfidence
        self.precision = precision
    }
}

/// One section of a saved song that was absent/unmatched in a shortened or cut episode version.
public struct ShowSongOmittedSectionRange: Codable, Equatable, Hashable, Sendable {
    public var sectionIndex: Int
    public var sectionStartMs: Int
    public var sectionEndMs: Int

    public init(sectionIndex: Int, sectionStartMs: Int, sectionEndMs: Int) {
        self.sectionIndex = sectionIndex
        self.sectionStartMs = sectionStartMs
        self.sectionEndMs = sectionEndMs
    }
}

/// Complete audio-first recognition result for one saved song inside an episode.
public struct ShowSongAudioMatch: Equatable, Sendable {
    public var slot: ThemeSlot
    /// Audio signature start in the episode (ms) for the primary/first matched section.
    public var audioStartMs: Int
    /// Offset from signature start `0` to the first saved lyric line (`SeasonThemeTemplate` `0 ms`).
    public var lyricOriginOffsetMs: Int
    /// Effective lyric start in the episode (`audioStartMs + lyricOriginOffsetMs`).
    public var lyricStartMs: Int { max(0, audioStartMs + lyricOriginOffsetMs) }
    /// Duration-weighted coarse descriptor confidence across matched sections (`0...1`).
    public var confidence: Double
    /// Fine sample-level normalized cross-correlation peak (`0...1`) when the fine pass ran.
    public var fineConfidence: Double?
    /// Peak minus strongest sidelobe outside `±10 ms` (measures non-ambiguity).
    public var finePeakMargin: Double?
    public var precision: ShowSongMatchPrecision
    public var matchedSections: [ShowSongMatchedSection]
    public var omittedSections: [ShowSongOmittedSectionRange]
    public var totalSections: Int
    public var isExtendedVersion: Bool

    public var isPartialMatch: Bool { !omittedSections.isEmpty }
    public var matchedSectionCount: Int { matchedSections.count }

    /// Fraction of the saved song's sections that matched in this episode (`0...1`).
    public var matchedCoverageRatio: Double {
        guard totalSections > 0 else { return 0 }
        return Double(matchedSections.count) / Double(totalSections)
    }

    /// True ONLY when the match is high-confidence AND verified to `Exact` (`<= 10 ms`) precision.
    public var isHighConfidenceExact: Bool {
        precision == .exact
            && confidence >= ShowSongAudioMatcher.autoApplyCoarseThreshold
            && (fineConfidence ?? 0) >= ShowSongAudioMatcher.fineExactConfidenceThreshold
            && matchedCoverageRatio >= ShowSongAudioMatcher.autoApplyMinCoverageRatio
    }

    /// Maps an audio-relative timestamp (in signature ms) to its matched section, or `nil` if omitted.
    public func matchedSection(forAudioRelativeMs relMs: Int) -> ShowSongMatchedSection? {
        if let direct = matchedSections.first(where: { relMs >= $0.sectionStartMs && relMs < $0.sectionEndMs }) {
            return direct
        }
        // Check whether `relMs` explicitly lies inside an omitted section first.
        if omittedSections.contains(where: { relMs >= $0.sectionStartMs && relMs < $0.sectionEndMs }) {
            return nil
        }
        // Lines just past the very first or very last boundary belong to that edge section only if matched.
        if let first = matchedSections.first, first.sectionIndex == 0, relMs < first.sectionStartMs,
           first.sectionStartMs - relMs <= 2_500 {
            return first
        }
        if let last = matchedSections.last, last.sectionIndex == totalSections - 1, relMs >= last.sectionEndMs,
           relMs - last.sectionEndMs <= 2_500 {
            return last
        }
        return nil
    }

    /// Computes the placed episode start for a template-relative timestamp, or `nil` when its section was omitted.
    public func placedMs(forTemplateRelativeMs templateRelativeMs: Int, startOffsetMs: Int = 0) -> Int? {
        let audioRelMs = lyricOriginOffsetMs + templateRelativeMs
        guard let section = matchedSection(forAudioRelativeMs: audioRelMs) else { return nil }
        return max(0, section.originMs + audioRelMs + startOffsetMs)
    }

    /// Returns the per-section episode origin (in template coordinates: `section.originMs + lyricOriginOffsetMs`)
    /// for a template-relative midpoint, or `nil` if omitted.
    public func templateOriginMs(forTemplateMidpointMs midpointMs: Int, startOffsetMs: Int = 0) -> Int? {
        let audioRelMs = lyricOriginOffsetMs + midpointMs
        guard let section = matchedSection(forAudioRelativeMs: audioRelMs) else { return nil }
        return max(0, section.originMs + lyricOriginOffsetMs + startOffsetMs)
    }

    public init(
        slot: ThemeSlot,
        audioStartMs: Int,
        lyricOriginOffsetMs: Int = 0,
        confidence: Double,
        fineConfidence: Double? = nil,
        finePeakMargin: Double? = nil,
        precision: ShowSongMatchPrecision,
        matchedSections: [ShowSongMatchedSection],
        omittedSections: [ShowSongOmittedSectionRange] = [],
        totalSections: Int,
        isExtendedVersion: Bool = false
    ) {
        self.slot = slot
        self.audioStartMs = max(0, audioStartMs)
        self.lyricOriginOffsetMs = lyricOriginOffsetMs
        self.confidence = confidence
        self.fineConfidence = fineConfidence
        self.finePeakMargin = finePeakMargin
        self.precision = precision
        self.matchedSections = matchedSections
        self.omittedSections = omittedSections
        self.totalSections = max(1, totalSections)
        self.isExtendedVersion = isExtendedVersion
    }
}

/// Precomputed single-pass coarse descriptors + 16 kHz PCM for one episode so scanning multiple
/// saved songs (and multiple sections per song) decodes and analyzes the episode audio AT MOST ONCE.
public struct AcousticEpisodeIndex: Sendable {
    public let samples: [Float]
    public let sampleRate: Int
    public let durationMs: Int
    let descriptors: [Float]
    let frameCount: Int
    let prefixEnergy: [Double]

    @concurrent
    public static func make(
        samples: [Float],
        sampleRate: Int = AcousticThemeFingerprint.sampleRate
    ) async throws -> AcousticEpisodeIndex {
        guard sampleRate == AcousticThemeFingerprint.sampleRate else {
            throw AcousticThemeFingerprint.FingerprintError.unsupportedSampleRate(sampleRate)
        }
        try Task.checkCancellation()
        let durationMs = samples.count * 1_000 / sampleRate
        guard samples.count >= AcousticThemeFingerprint.frameLength + AcousticThemeFingerprint.deltaSpan * AcousticThemeFingerprint.hopLength else {
            return AcousticEpisodeIndex(
                samples: samples,
                sampleRate: sampleRate,
                durationMs: durationMs,
                descriptors: [],
                frameCount: 0,
                prefixEnergy: [0]
            )
        }
        let (frames, count) = try AcousticThemeFingerprint.descriptors(samples)
        let bandCount = AcousticThemeFingerprint.bandCount
        var prefix = [Double](repeating: 0, count: count + 1)
        for frame in 0..<count {
            if frame % AcousticThemeFingerprint.cancellationStride == 0 {
                try Task.checkCancellation()
            }
            let row = frames[(frame * bandCount)..<((frame + 1) * bandCount)]
            prefix[frame + 1] = prefix[frame] + Double(vDSP.sumOfSquares(row))
        }
        return AcousticEpisodeIndex(
            samples: samples,
            sampleRate: sampleRate,
            durationMs: durationMs,
            descriptors: frames,
            frameCount: count,
            prefixEnergy: prefix
        )
    }
}

/// Native Accelerate (`vDSP`) audio signature generator, section matcher, and sub-frame (`<= 10 ms`) fine aligner.
public enum ShowSongAudioMatcher: Sendable {
    /// Minimum coarse NCC score for a whole-song or section hit without fine confirmation.
    public static let defaultCoarseThreshold: Double = 0.50
    /// Lower coarse candidate floor permitted ONLY when verified by sample-level Exact fine alignment (e.g. heavy speech over song).
    static let fineConfirmedCoarseFloor: Double = 0.42
    /// Minimum coarse confidence required for automatic post-extraction apply.
    public static let autoApplyCoarseThreshold: Double = 0.65
    /// Minimum matched section coverage fraction for automatic post-extraction apply.
    public static let autoApplyMinCoverageRatio: Double = 0.50
    /// Minimum fine normalized cross-correlation peak to claim `Exact` timing (`<= 10 ms`).
    public static let fineExactConfidenceThreshold: Double = 0.42
    /// Minimum separation between winning fine peak and strongest sidelobe outside `±10 ms` (rejects periodic ambiguity).
    public static let fineExactMarginThreshold: Double = 0.12
    /// Minimum ratio between winning fine peak and strongest runner-up sidelobe outside `±10 ms`.
    public static let fineExactPeakRatioThreshold: Double = 1.25
    /// Search half-window around each coarse hit (`±160 ms` covers `±2.5` coarse 64 ms hops).
    public static let fineSearchRadiusMs: Int = 160
    /// Main-lobe guard around winning lag (`±10 ms`) when measuring sidelobe ambiguity.
    static let fineSidelobeGuardMs: Int = 10
    /// Tolerance for grouping coarse section hits into the same contiguous song origin.
    static let coarseOriginToleranceMs: Int = 260
    /// Maximum allowed bridge insertion in an extended version (ms).
    static let maxExtendedBridgeMs: Int = 90_000

    /// Symmetric 15-tap Hann-windowed sinc lowpass FIR (`fc = 3_200 Hz` at `16 kHz`) for alias-free 2× decimation to `8 kHz`.
    static let decimationKernel: [Float] = {
        let tapCount = 15
        let half = tapCount / 2
        let cutoff = 3_200.0 / 16_000.0 // normalized cycles/sample (< 0.25 Nyquist of 8 kHz)
        var kernel = [Double](repeating: 0, count: tapCount)
        for i in 0..<tapCount {
            let n = Double(i - half)
            let sinc: Double = (i == half) ? (2.0 * cutoff) : (sin(2.0 * .pi * cutoff * n) / (.pi * n))
            let hann = 0.5 * (1.0 - cos(2.0 * .pi * Double(i) / Double(tapCount - 1)))
            kernel[i] = sinc * hann
        }
        let sum = kernel.reduce(0, +)
        return kernel.map { Float($0 / sum) }
    }()

    // MARK: - Section Partitioning

    struct SectionSpan: Equatable, Sendable {
        let index: Int
        let frameStart: Int
        let frameEnd: Int
        let startMs: Int
        let endMs: Int
        var frameCount: Int { frameEnd - frameStart }
    }

    static func sectionSpans(frameCount: Int, durationMs: Int) -> [SectionSpan] {
        guard frameCount > 0, durationMs > 0 else { return [] }
        let sectionCount: Int
        if durationMs < 6_000 || frameCount < 72 {
            sectionCount = 1
        } else if durationMs < 12_000 {
            sectionCount = 2
        } else if durationMs < 24_000 {
            sectionCount = min(4, max(2, Int((Double(durationMs) / 4_500.0).rounded())))
        } else if durationMs < 50_000 {
            sectionCount = 4
        } else {
            sectionCount = min(6, max(4, Int((Double(durationMs) / 15_000.0).rounded())))
        }
        let clampedCount = max(1, min(sectionCount, max(1, frameCount / 36)))
        var spans: [SectionSpan] = []
        spans.reserveCapacity(clampedCount)
        for idx in 0..<clampedCount {
            let fStart = idx * frameCount / clampedCount
            let fEnd = (idx + 1) * frameCount / clampedCount
            let msStart = idx * durationMs / clampedCount
            let msEnd = (idx + 1) * durationMs / clampedCount
            guard fEnd > fStart else { continue }
            spans.append(SectionSpan(index: idx, frameStart: fStart, frameEnd: fEnd, startMs: msStart, endMs: msEnd))
        }
        return spans
    }

    static func sectionSpans(for signature: AcousticThemeSignature, fineReference: ShowSongFineAudioReference?) -> [SectionSpan] {
        if let fine = fineReference, !fine.anchors.isEmpty {
            let sorted = fine.anchors.sorted { $0.sectionIndex < $1.sectionIndex }
            let hopMs = Double(signature.hopLength) * 1_000.0 / Double(signature.sampleRate)
            var spans: [SectionSpan] = []
            for anchor in sorted {
                let fStart = max(0, min(signature.frameCount - 1, Int((Double(anchor.sectionStartMs) / hopMs).rounded())))
                let fEnd: Int = if anchor.sectionIndex == sorted.last?.sectionIndex {
                    signature.frameCount
                } else {
                    max(fStart + 1, min(signature.frameCount, Int((Double(anchor.sectionEndMs) / hopMs).rounded())))
                }
                if fEnd > fStart {
                    spans.append(SectionSpan(
                        index: anchor.sectionIndex,
                        frameStart: fStart,
                        frameEnd: fEnd,
                        startMs: anchor.sectionStartMs,
                        endMs: anchor.sectionEndMs
                    ))
                }
            }
            if !spans.isEmpty { return spans }
        }
        return sectionSpans(frameCount: signature.frameCount, durationMs: signature.durationMs)
    }

    // MARK: - Signature Generation

    /// Generates a complete `ShowSongAudioSignature` containing BOTH the coarse `AcousticThemeSignature`
    /// and the compact 8 kHz `ShowSongFineAudioReference` anchor snippets for every section.
    @concurrent
    public static func makeSignature(
        slot: ThemeSlot,
        label: String? = nil,
        samples: [Float],
        sampleRate: Int = AcousticThemeFingerprint.sampleRate,
        lyricOriginOffsetMs: Int = 0
    ) async throws -> ShowSongAudioSignature {
        let resolvedLabel = (label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? label!.trimmingCharacters(in: .whitespacesAndNewlines)
            : slot.title
        let coarse = try await AcousticThemeFingerprint.makeSignature(
            label: resolvedLabel,
            samples: samples,
            sampleRate: sampleRate
        )
        try Task.checkCancellation()
        let spans = sectionSpans(frameCount: coarse.frameCount, durationMs: coarse.durationMs)
        let fine = try makeFineReference(samples16k: samples, spans: spans, durationMs: coarse.durationMs)
        return ShowSongAudioSignature(
            slot: slot,
            signature: coarse,
            fineReference: fine,
            lyricOriginOffsetMs: lyricOriginOffsetMs == 0 ? nil : lyricOriginOffsetMs
        )
    }

    /// Decimates a slice of 16 kHz PCM to 8 kHz using a symmetric 15-tap anti-alias FIR.
    /// The returned sample `k` aligns with input sample `startIndex16k + 2 * k` with zero group-delay bias.
    static func decimateSliceTo8k(
        from samples16k: [Float],
        startIndex16k: Int,
        outputCount8k: Int
    ) -> [Float] {
        guard outputCount8k > 0 else { return [] }
        let kernel = decimationKernel
        let half = kernel.count / 2
        let n = samples16k.count
        var out = [Float](repeating: 0, count: outputCount8k)
        samples16k.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for k in 0..<outputCount8k {
                let center = startIndex16k + k * 2
                var acc: Float = 0
                if center >= half && center + half < n {
                    let sliceStart = center - half
                    for t in 0..<kernel.count {
                        acc += base[sliceStart + t] * kernel[t]
                    }
                } else {
                    for t in 0..<kernel.count {
                        let idx = center + t - half
                        if idx >= 0 && idx < n {
                            acc += base[idx] * kernel[t]
                        }
                    }
                }
                out[k] = acc
            }
        }
        return out
    }

    private static func makeFineReference(
        samples16k: [Float],
        spans: [SectionSpan],
        durationMs: Int
    ) throws -> ShowSongFineAudioReference {
        let fineRate = ShowSongFineAudioReference.referenceSampleRate
        let total8k = samples16k.count / 2
        var anchors: [ShowSongFineAudioReference.Anchor] = []
        anchors.reserveCapacity(spans.count)

        for span in spans {
            try Task.checkCancellation()
            let secStart8k = max(0, min(total8k, span.startMs * fineRate / 1_000))
            let secEnd8k = max(secStart8k, min(total8k, span.endMs * fineRate / 1_000))
            let secLen8k = secEnd8k - secStart8k
            guard secLen8k >= 800 else { continue }

            let targetMs = min(
                ShowSongFineAudioReference.defaultAnchorDurationMs,
                max(ShowSongFineAudioReference.minAnchorDurationMs, (span.endMs - span.startMs) * 45 / 100)
            )
            let anchorLen8k = min(secLen8k, targetMs * fineRate / 1_000)
            guard anchorLen8k >= 800 else { continue }

            // Decimate the section once and choose the highest-variation non-silent window inside it.
            let sec8k = decimateSliceTo8k(from: samples16k, startIndex16k: secStart8k * 2, outputCount8k: secLen8k)
            let step8k = max(1, fineRate / 10) // 100 ms steps
            var bestLocalStart = max(0, (secLen8k - anchorLen8k) / 2)
            var bestScore: Double = -1

            var pos = 0
            while pos + anchorLen8k <= secLen8k {
                let slice = Array(sec8k[pos..<(pos + anchorLen8k)])
                let mean = vDSP.mean(slice)
                var centered = slice
                vDSP.add(-mean, slice, result: &centered)
                let energy = Double(vDSP.sumOfSquares(centered))
                // Prefer windows with rich transient variation (first-difference energy × RMS).
                var diffEnergy = 0.0
                for i in 1..<centered.count {
                    let d = Double(centered[i] - centered[i - 1])
                    diffEnergy += d * d
                }
                let score = energy.squareRoot() * diffEnergy.squareRoot()
                if score > bestScore {
                    bestScore = score
                    bestLocalStart = pos
                }
                pos += step8k
            }

            let chosen = Array(sec8k[bestLocalStart..<(bestLocalStart + anchorLen8k)])
            let mean = vDSP.mean(chosen)
            var zeroMean = chosen
            vDSP.add(-mean, chosen, result: &zeroMean)
            let peak = vDSP.maximumMagnitude(zeroMean)
            guard peak > 1e-6 else { continue }

            let scale = peak / 127.0
            let quantized = Data(zeroMean.map { UInt8(bitPattern: Int8(max(-127, min(127, ($0 / scale).rounded())))) })
            anchors.append(ShowSongFineAudioReference.Anchor(
                sectionIndex: span.index,
                sectionStartMs: span.startMs,
                sectionEndMs: span.endMs,
                offsetSamples: secStart8k + bestLocalStart,
                sampleCount: anchorLen8k,
                scale: scale,
                quantizedSamples: quantized
            ))
        }

        return ShowSongFineAudioReference(
            sampleRate: fineRate,
            durationMs: durationMs,
            anchors: anchors
        )
    }

    // MARK: - Multi-Song Batch Match (Single Decode)

    /// Builds `AcousticEpisodeIndex` ONCE and matches every provided `ShowSongAudioSignature` cooperatively.
    @concurrent
    public static func matchAll(
        signatures: [ShowSongAudioSignature],
        in samples: [Float],
        sampleRate: Int = AcousticThemeFingerprint.sampleRate,
        threshold: Double = ShowSongAudioMatcher.defaultCoarseThreshold
    ) async throws -> [ThemeSlot: ShowSongAudioMatch] {
        guard !signatures.isEmpty else { return [:] }
        let index = try await AcousticEpisodeIndex.make(samples: samples, sampleRate: sampleRate)
        var results: [ThemeSlot: ShowSongAudioMatch] = [:]
        for sig in signatures {
            try Task.checkCancellation()
            if let hit = try await match(songSignature: sig, in: index, threshold: threshold) {
                results[sig.slot] = hit
            }
        }
        return results
    }

    // MARK: - Section + Fine Matching

    private struct CoarseHit: Equatable, Sendable {
        let sectionIndex: Int
        let span: SectionSpan
        let episodeFrame: Int
        let episodeStartMs: Int
        let episodeEndMs: Int
        let originMs: Int
        let score: Double
    }

    /// Matches one `ShowSongAudioSignature` against a precomputed `AcousticEpisodeIndex`:
    /// 1. Coarse whole-song + section-level search (supports full, shortened/TV-cut, and extended versions).
    /// 2. Section offset consistency and monotonic non-overlapping chain verification.
    /// 3. Second-pass sample-level cross-correlation (`<= 10 ms`) per contiguous section group, falling back
    ///    to the coarse offset with `.approximate` whenever fine correlation is low-confidence or ambiguous.
    @concurrent
    public static func match(
        songSignature: ShowSongAudioSignature,
        in index: AcousticEpisodeIndex,
        threshold: Double = ShowSongAudioMatcher.defaultCoarseThreshold
    ) async throws -> ShowSongAudioMatch? {
        let signature = songSignature.signature
        guard signature.sampleRate == index.sampleRate,
              signature.frameLength == AcousticThemeFingerprint.frameLength,
              signature.hopLength == AcousticThemeFingerprint.hopLength,
              signature.bandCount == AcousticThemeFingerprint.bandCount,
              signature.frameCount > 0,
              signature.quantizedFrames.count == signature.frameCount * signature.bandCount
        else {
            throw AcousticThemeFingerprint.FingerprintError.incompatibleSignature
        }

        try Task.checkCancellation()
        let needle = signature.descriptorFrames()
        let needleNorm = Double(vDSP.sumOfSquares(needle)).squareRoot()
        guard needleNorm > 0 else { return nil }
        guard index.frameCount > 0 else { return nil }

        let spans = sectionSpans(for: signature, fineReference: songSignature.fineReference)
        guard !spans.isEmpty else { return nil }

        let hopMs = Double(signature.hopLength) * 1_000.0 / Double(signature.sampleRate)
        let bandCount = signature.bandCount

        // Helper: score one descriptor slice of `needle` at one specific frame offset in `index`.
        func scoreSlice(needleFrameStart: Int, frameLen: Int, atEpisodeFrame epFrame: Int) -> Double {
            guard epFrame >= 0, epFrame + frameLen <= index.frameCount else { return 0 }
            let nStart = needleFrameStart * bandCount
            let len = frameLen * bandCount
            let slice = needle[nStart..<(nStart + len)]
            let nEnergy = Double(vDSP.sumOfSquares(slice))
            let hEnergy = index.prefixEnergy[epFrame + frameLen] - index.prefixEnergy[epFrame]
            guard nEnergy > 0, hEnergy > 0 else { return 0 }
            let hStart = epFrame * bandCount
            let dot = Double(vDSP.dot(index.descriptors[hStart..<(hStart + len)], slice))
            return min(1, max(0, dot / (nEnergy.squareRoot() * hEnergy.squareRoot())))
        }

        // Helper: find top non-overlapping coarse peaks for a descriptor slice across the whole episode.
        func topPeaks(needleFrameStart: Int, frameLen: Int, minScore: Double, maxPeaks: Int = 3) throws -> [(frame: Int, score: Double)] {
            guard index.frameCount >= frameLen else { return [] }
            let nStart = needleFrameStart * bandCount
            let len = frameLen * bandCount
            let slice = Array(needle[nStart..<(nStart + len)])
            let nNorm = Double(vDSP.sumOfSquares(slice)).squareRoot()
            guard nNorm > 0 else { return [] }

            let maxOffset = index.frameCount - frameLen
            var scores = [Double](repeating: 0, count: maxOffset + 1)
            for offset in 0...maxOffset {
                if offset % AcousticThemeFingerprint.cancellationStride == 0 {
                    try Task.checkCancellation()
                }
                let hEnergy = index.prefixEnergy[offset + frameLen] - index.prefixEnergy[offset]
                guard hEnergy > 0 else { continue }
                let hStart = offset * bandCount
                let dot = Double(vDSP.dot(index.descriptors[hStart..<(hStart + len)], slice))
                scores[offset] = dot / (nNorm * hEnergy.squareRoot())
            }

            let minSeparation = max(8, frameLen / 2)
            var peaks: [(frame: Int, score: Double)] = []
            for _ in 0..<maxPeaks {
                var bestIdx = -1
                var bestVal = minScore
                for i in 0...maxOffset {
                    let s = scores[i]
                    guard s >= bestVal else { continue }
                    if peaks.contains(where: { abs($0.frame - i) < minSeparation }) { continue }
                    bestVal = s
                    bestIdx = i
                }
                guard bestIdx >= 0 else { break }
                peaks.append((bestIdx, min(1, bestVal)))
            }
            return peaks
        }

        // 1. Whole-song coarse probe (fast path when full song is present intact).
        let wholePeaks = try topPeaks(needleFrameStart: 0, frameLen: signature.frameCount, minScore: max(0.35, threshold - 0.15), maxPeaks: 2)
        let wholeBest = wholePeaks.first

        // If whole song hits cleanly and EVERY section passes at that exact whole-song offset, skip redundant per-section full scans.
        var chosenHits: [CoarseHit]?
        if let whole = wholeBest, whole.score >= threshold {
            var allPass = true
            var directHits: [CoarseHit] = []
            for span in spans {
                let epFrame = whole.frame + span.frameStart
                let s = scoreSlice(needleFrameStart: span.frameStart, frameLen: span.frameCount, atEpisodeFrame: epFrame)
                if s < threshold {
                    allPass = false
                    break
                }
                let epStartMs = Int((Double(epFrame) * hopMs).rounded())
                let epEndMs = min(index.durationMs, epStartMs + (span.endMs - span.startMs))
                directHits.append(CoarseHit(
                    sectionIndex: span.index,
                    span: span,
                    episodeFrame: epFrame,
                    episodeStartMs: epStartMs,
                    episodeEndMs: epEndMs,
                    originMs: epStartMs - span.startMs,
                    score: s
                ))
            }
            if allPass, !directHits.isEmpty {
                chosenHits = directHits
            }
        }

        // 2. Section-level coarse search & offset consistency verification (shortened / cut / extended / partial-speech cases).
        let sectionCandidateFloor = songSignature.hasFineAlignment ? min(threshold, fineConfirmedCoarseFloor) : threshold
        if chosenHits == nil {
            var candidatesBySection: [[CoarseHit]] = Array(repeating: [], count: spans.count)
            for (pos, span) in spans.enumerated() {
                try Task.checkCancellation()
                var peaks = try topPeaks(needleFrameStart: span.frameStart, frameLen: span.frameCount, minScore: sectionCandidateFloor, maxPeaks: 3)
                if let whole = wholeBest {
                    let expectedFrame = whole.frame + span.frameStart
                    let directScore = scoreSlice(needleFrameStart: span.frameStart, frameLen: span.frameCount, atEpisodeFrame: expectedFrame)
                    if directScore >= sectionCandidateFloor && !peaks.contains(where: { abs($0.frame - expectedFrame) < 6 }) {
                        peaks.append((expectedFrame, directScore))
                    }
                }
                candidatesBySection[pos] = peaks.map { peak in
                    let epStartMs = Int((Double(peak.frame) * hopMs).rounded())
                    let epEndMs = min(index.durationMs, epStartMs + (span.endMs - span.startMs))
                    return CoarseHit(
                        sectionIndex: span.index,
                        span: span,
                        episodeFrame: peak.frame,
                        episodeStartMs: epStartMs,
                        episodeEndMs: epEndMs,
                        originMs: epStartMs - span.startMs,
                        score: peak.score
                    )
                }
            }
            chosenHits = selectConsistentSectionChain(
                candidatesBySection: candidatesBySection,
                totalDurationMs: signature.durationMs,
                totalSections: spans.count
            )
        }

        guard let verifiedHits = chosenHits, !verifiedHits.isEmpty else { return nil }

        // Require sufficient evidence so similar-but-different songs never false-match on one noisy fragment:
        // - K == 1: single hit >= max(threshold, 0.52)
        // - K == 2: either both sections matched, OR 1 section with strong confidence >= 0.65
        // - K >= 3: at least 2 consistent sections matched (unless 1 section is extremely strong >= 0.78)
        let avgCoarse = verifiedHits.map(\.score).reduce(0, +) / Double(verifiedHits.count)
        if spans.count >= 3 && verifiedHits.count == 1 && avgCoarse < 0.78 {
            return nil
        }
        if spans.count == 2 && verifiedHits.count == 1 && avgCoarse < 0.65 {
            return nil
        }

        // 3. Group matched sections into contiguous consistent-origin runs (1 run for normal/truncated, 2+ runs for spliced/extended).
        var groups: [[CoarseHit]] = []
        for hit in verifiedHits {
            if let lastGroup = groups.last,
               let prev = lastGroup.last,
               abs(hit.originMs - prev.originMs) <= coarseOriginToleranceMs {
                groups[groups.count - 1].append(hit)
            } else {
                groups.append([hit])
            }
        }

        // Detect extended version: consecutive groups where the later section starts strictly later in song-origin time.
        var isExtended = false
        for g in 1..<groups.count {
            let prevOrigin = medianInt(groups[g - 1].map(\.originMs))
            let nextOrigin = medianInt(groups[g].map(\.originMs))
            if nextOrigin - prevOrigin > coarseOriginToleranceMs {
                isExtended = true
            }
        }

        // 4. Second-pass sample-level fine alignment per consistent group.
        let anchorsBySection: [Int: ShowSongFineAudioReference.Anchor] = {
            guard let fine = songSignature.fineReference else { return [:] }
            return Dictionary(uniqueKeysWithValues: fine.anchors.map { ($0.sectionIndex, $0) })
        }()

        var finalSections: [ShowSongMatchedSection] = []
        var finePeaks: [Double] = []
        var fineMargins: [Double] = []
        var allGroupsExact = true

        for group in groups {
            try Task.checkCancellation()
            let groupCoarseOriginMs = medianInt(group.map(\.originMs))
            let groupAnchors = group.compactMap { anchorsBySection[$0.sectionIndex] }
            let fineResult = fineAlign(
                anchors: groupAnchors,
                coarseOriginMs: groupCoarseOriginMs,
                episodeSamples16k: index.samples
            )

            let resolvedOriginMs: Int
            let groupPrecision: ShowSongMatchPrecision
            if let fine = fineResult, fine.isExact {
                resolvedOriginMs = fine.refinedOriginMs
                groupPrecision = .exact
                finePeaks.append(fine.peak)
                fineMargins.append(fine.margin)
            } else {
                // Low-confidence, ambiguous, or missing fine reference -> keep coarse offset and label Approximate!
                resolvedOriginMs = max(0, groupCoarseOriginMs)
                groupPrecision = .approximate
                allGroupsExact = false
                if let fine = fineResult {
                    finePeaks.append(fine.peak)
                    fineMargins.append(fine.margin)
                }
            }

            for hit in group {
                let epStart = max(0, resolvedOriginMs + hit.span.startMs)
                let epEnd = min(index.durationMs, epStart + (hit.span.endMs - hit.span.startMs))
                finalSections.append(ShowSongMatchedSection(
                    sectionIndex: hit.sectionIndex,
                    sectionStartMs: hit.span.startMs,
                    sectionEndMs: hit.span.endMs,
                    episodeStartMs: epStart,
                    episodeEndMs: epEnd,
                    originMs: resolvedOriginMs,
                    coarseConfidence: hit.score,
                    fineConfidence: fineResult?.peak,
                    precision: groupPrecision
                ))
            }
        }

        finalSections.sort { $0.sectionIndex < $1.sectionIndex }
        let matchedIndices = Set(finalSections.map(\.sectionIndex))
        let omitted = spans.filter { !matchedIndices.contains($0.index) }.map {
            ShowSongOmittedSectionRange(sectionIndex: $0.index, sectionStartMs: $0.startMs, sectionEndMs: $0.endMs)
        }

        let weightedCoarse: Double = {
            var wSum = 0.0
            var totalW = 0.0
            for sec in finalSections {
                let w = Double(max(1, sec.sectionEndMs - sec.sectionStartMs))
                wSum += sec.coarseConfidence * w
                totalW += w
            }
            return totalW > 0 ? wSum / totalW : avgCoarse
        }()

        let primaryOriginMs = finalSections.first?.originMs ?? 0
        let overallPrecision: ShowSongMatchPrecision = (allGroupsExact && !finePeaks.isEmpty) ? .exact : .approximate
        let overallFineConfidence = finePeaks.isEmpty ? nil : (finePeaks.reduce(0, +) / Double(finePeaks.count))
        let overallFineMargin = fineMargins.isEmpty ? nil : fineMargins.min()

        // Any match whose coarse confidence sat below `threshold` is ONLY accepted when confirmed by Exact fine alignment.
        if weightedCoarse < threshold && overallPrecision != .exact {
            return nil
        }

        return ShowSongAudioMatch(
            slot: songSignature.slot,
            audioStartMs: max(0, primaryOriginMs),
            lyricOriginOffsetMs: songSignature.lyricOriginOffsetMs ?? 0,
            confidence: min(1, max(0, weightedCoarse)),
            fineConfidence: overallFineConfidence,
            finePeakMargin: overallFineMargin,
            precision: overallPrecision,
            matchedSections: finalSections,
            omittedSections: omitted,
            totalSections: spans.count,
            isExtendedVersion: isExtended
        )
    }

    // MARK: - Consistent Monotonic Section Chain Selection

    private static func selectConsistentSectionChain(
        candidatesBySection: [[CoarseHit]],
        totalDurationMs: Int,
        totalSections: Int
    ) -> [CoarseHit]? {
        // Flatten candidates in section order.
        let allHits = candidatesBySection.flatMap { $0 }
        guard !allHits.isEmpty else { return nil }

        // First: evaluate best single-origin cluster (every matched section shares the same song origin ±260 ms).
        var bestSingleCluster: [CoarseHit] = []
        var bestSingleScore = -Double.infinity
        for seed in allHits {
            var cluster: [CoarseHit] = []
            for sectionHits in candidatesBySection {
                if let match = sectionHits
                    .filter({ abs($0.originMs - seed.originMs) <= coarseOriginToleranceMs })
                    .max(by: { $0.score < $1.score }) {
                    cluster.append(match)
                }
            }
            let total = cluster.map(\.score).reduce(0, +)
            if total > bestSingleScore {
                bestSingleScore = total
                bestSingleCluster = cluster
            }
        }

        // Second: monotonic DP supporting middle-cut (omitted sections with earlier shift) and extended bridge (later shift).
        // Each state is one candidate hit; transition from `prev` (section i) to `next` (section j > i).
        struct DPNode {
            let hit: CoarseHit
            let score: Double
            let prevIndex: Int?
            let firstEpisodeStartMs: Int
        }

        let ordered = allHits.sorted { ($0.sectionIndex, $0.episodeStartMs) < ($1.sectionIndex, $1.episodeStartMs) }
        var nodes: [DPNode] = []
        nodes.reserveCapacity(ordered.count)
        let maxTotalSpanMs = totalDurationMs + maxExtendedBridgeMs + 30_000

        for hit in ordered {
            var bestScore = hit.score
            var bestPrev: Int? = nil
            var bestFirstStart = hit.episodeStartMs

            for pIdx in nodes.indices {
                let prev = nodes[pIdx]
                guard prev.hit.sectionIndex < hit.sectionIndex else { continue }
                // Strictly non-overlapping in episode time (allowing coarse hop jitter).
                guard hit.episodeStartMs >= prev.hit.episodeEndMs - coarseOriginToleranceMs else { continue }
                // Bounded total episode span so two unrelated hits minutes apart never chain.
                guard hit.episodeEndMs - prev.firstEpisodeStartMs <= maxTotalSpanMs else { continue }

                let originDelta = hit.originMs - prev.hit.originMs
                let isSameOrigin = abs(originDelta) <= coarseOriginToleranceMs
                let skippedSections = hit.sectionIndex - prev.hit.sectionIndex - 1

                if isSameOrigin {
                    // Consistent origin gets a strong coherence bonus!
                    let candidateScore = prev.score + hit.score + 0.35
                    if candidateScore > bestScore {
                        bestScore = candidateScore
                        bestPrev = pIdx
                        bestFirstStart = prev.firstEpisodeStartMs
                    }
                } else if originDelta < -coarseOriginToleranceMs {
                    // Middle-cut (shortened): requires at least one omitted section between `prev` and `hit`
                    // so sections actually spliced closer together rather than impossibly compressing.
                    guard skippedSections >= 1 else { continue }
                    let candidateScore = prev.score + hit.score + 0.05
                    if candidateScore > bestScore {
                        bestScore = candidateScore
                        bestPrev = pIdx
                        bestFirstStart = prev.firstEpisodeStartMs
                    }
                } else if originDelta > coarseOriginToleranceMs {
                    // Extended bridge inserted between sections: cap bridge length.
                    guard hit.episodeStartMs - prev.hit.episodeEndMs <= maxExtendedBridgeMs else { continue }
                    let candidateScore = prev.score + hit.score + 0.05
                    if candidateScore > bestScore {
                        bestScore = candidateScore
                        bestPrev = pIdx
                        bestFirstStart = prev.firstEpisodeStartMs
                    }
                }
            }

            nodes.append(DPNode(hit: hit, score: bestScore, prevIndex: bestPrev, firstEpisodeStartMs: bestFirstStart))
        }

        var dpChain: [CoarseHit] = []
        if let bestEnd = nodes.indices.max(by: { nodes[$0].score < nodes[$1].score }) {
            var cur: Int? = bestEnd
            while let idx = cur {
                dpChain.append(nodes[idx].hit)
                cur = nodes[idx].prevIndex
            }
            dpChain.reverse()
        }

        // Prefer the DP chain when it captures strictly more verified sections than the best single-origin cluster
        // (middle-cut or extended version); otherwise keep the clean single-origin cluster.
        if dpChain.count > bestSingleCluster.count {
            return dpChain
        }
        return bestSingleCluster.isEmpty ? nil : bestSingleCluster
    }

    // MARK: - Second-Pass Fine Sample-Level Cross-Correlation

    private struct FineAlignmentResult {
        let refinedOriginMs: Int
        let peak: Double
        let margin: Double
        let isExact: Bool
    }

    private static func fineAlign(
        anchors: [ShowSongFineAudioReference.Anchor],
        coarseOriginMs: Int,
        episodeSamples16k: [Float]
    ) -> FineAlignmentResult? {
        guard !anchors.isEmpty, !episodeSamples16k.isEmpty else { return nil }

        let fineRate = ShowSongFineAudioReference.referenceSampleRate
        let searchRadius8k = fineSearchRadiusMs * fineRate / 1_000
        let lagCount = searchRadius8k * 2 + 1
        let guardSamples8k = fineSidelobeGuardMs * fineRate / 1_000
        let coarseOrigin16k = Int((Double(coarseOriginMs) * Double(AcousticThemeFingerprint.sampleRate) / 1_000.0).rounded())

        var weightedCurve = [Double](repeating: 0, count: lagCount)
        var totalWeight = 0.0
        var strongAnchorBestLags: [Int] = []
        var bestSingleAnchorPeak = -Double.infinity

        for anchor in anchors {
            let ref = anchor.decodedSamples()
            let L = ref.count
            guard L >= 400 else { continue }

            // Ensure reference is zero-mean and compute its L2 norm.
            let refMean = vDSP.mean(ref)
            var zeroRef = ref
            vDSP.add(-refMean, ref, result: &zeroRef)
            let refNorm = Double(vDSP.sumOfSquares(zeroRef)).squareRoot()
            guard refNorm > 1e-6 else { continue }

            // Extract target search window `[coarseOrigin16k + anchor16k - searchRadius16k, + L*2 + 2*searchRadius16k]`.
            let targetStart16k = coarseOrigin16k + anchor.offsetSamples * 2 - searchRadius8k * 2
            let targetCount8k = L + lagCount - 1
            let target = decimateSliceTo8k(from: episodeSamples16k, startIndex16k: targetStart16k, outputCount8k: targetCount8k)
            guard target.count == targetCount8k else { continue }

            // Compute exact finite-window zero-mean normalized cross-correlation at every 0.125 ms lag via vDSP_conv.
            // Positive filter stride (+1) computes cross-correlation: C[n] = sum_{p=0}^{L-1} target[n + p] * zeroRef[p].
            var rawCorr = [Float](repeating: 0, count: lagCount)
            target.withUnsafeBufferPointer { tBuf in
                zeroRef.withUnsafeBufferPointer { rBuf in
                    rawCorr.withUnsafeMutableBufferPointer { oBuf in
                        vDSP_conv(
                            tBuf.baseAddress!, 1,
                            rBuf.baseAddress!, 1,
                            oBuf.baseAddress!, 1,
                            vDSP_Length(lagCount),
                            vDSP_Length(L)
                        )
                    }
                }
            }

            var sumX = [Double](repeating: 0, count: targetCount8k + 1)
            var sumX2 = [Double](repeating: 0, count: targetCount8k + 1)
            for i in 0..<targetCount8k {
                let v = Double(target[i])
                sumX[i + 1] = sumX[i] + v
                sumX2[i + 1] = sumX2[i] + v * v
            }

            let invL = 1.0 / Double(L)
            var ncc = [Double](repeating: 0, count: lagCount)
            var anchorBestVal = -Double.infinity
            var anchorBestLag = searchRadius8k

            for lag in 0..<lagCount {
                let s1 = sumX[lag + L] - sumX[lag]
                let s2 = sumX2[lag + L] - sumX2[lag]
                let varianceEnergy = max(0.0, s2 - s1 * s1 * invL)
                guard varianceEnergy > 1e-10 else { continue }
                let val = Double(rawCorr[lag]) / (refNorm * varianceEnergy.squareRoot())
                ncc[lag] = val
                if val > anchorBestVal {
                    anchorBestVal = val
                    anchorBestLag = lag
                }
            }

            guard anchorBestVal.isFinite else { continue }
            bestSingleAnchorPeak = max(bestSingleAnchorPeak, anchorBestVal)

            // Weight cleaner anchors more heavily so speech talking over one anchor never drags down clean anchors.
            let clamped = max(0.0, anchorBestVal)
            let weight = max(0.05, clamped * clamped)
            for lag in 0..<lagCount {
                weightedCurve[lag] += weight * ncc[lag]
            }
            totalWeight += weight

            if anchorBestVal >= fineExactConfidenceThreshold {
                strongAnchorBestLags.append(anchorBestLag)
            }
        }

        guard totalWeight > 0 else { return nil }

        // Normalize combined multi-anchor NCC curve and find winning lag + strongest sidelobe outside ±10 ms guard.
        var bestLag = searchRadius8k
        var bestPeak = -Double.infinity
        for lag in 0..<lagCount {
            let v = weightedCurve[lag] / totalWeight
            weightedCurve[lag] = v
            if v > bestPeak {
                bestPeak = v
                bestLag = lag
            }
        }

        var runnerUp = 0.0
        for lag in 0..<lagCount where abs(lag - bestLag) > guardSamples8k {
            if weightedCurve[lag] > runnerUp {
                runnerUp = weightedCurve[lag]
            }
        }

        let peak = min(1, max(0, bestPeak))
        let margin = peak - runnerUp

        // Check multi-anchor lag consensus: if multiple anchors were strong, at least half must agree within ±10 ms of bestLag.
        let consensusOK: Bool = {
            guard strongAnchorBestLags.count >= 2 else { return true }
            let agreeing = strongAnchorBestLags.count { abs($0 - bestLag) <= guardSamples8k }
            return agreeing * 2 >= strongAnchorBestLags.count
        }()

        let isExact = peak >= fineExactConfidenceThreshold
            && margin >= fineExactMarginThreshold
            && peak >= max(0.01, runnerUp) * fineExactPeakRatioThreshold
            && consensusOK

        let deltaSamples = bestLag - searchRadius8k
        let deltaMs = Double(deltaSamples) * 1_000.0 / Double(fineRate)
        let refinedOriginMs = max(0, Int((Double(coarseOriginMs) + deltaMs).rounded()))

        return FineAlignmentResult(
            refinedOriginMs: refinedOriginMs,
            peak: peak,
            margin: margin,
            isExact: isExact
        )
    }

    private static func medianInt(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
