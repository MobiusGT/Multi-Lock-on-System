import Accelerate
import Foundation

/// Compact, deterministic OP/ED theme fingerprint stored in `.zgmfx` `signatures/`.
///
/// Each row is the 128 ms change of cube-root–compressed band energy (24 log-spaced bands, 150 Hz–7.6 kHz).
/// Deltas ignore steady-state tone and the window-normalized matcher ignores overall loudness, while the
/// compression keeps the dominant theme ahead of quieter dialogue or SFX. Rows are Int8-quantized row-major.
public struct AcousticThemeSignature: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// e.g. `OP1`, `ED2`.
    public var label: String
    public var sampleRate: Int
    public var frameLength: Int
    public var hopLength: Int
    public var bandCount: Int
    public var frameCount: Int
    public var durationMs: Int
    /// Dequantization factor: `Float(Int8) * scale`.
    public var scale: Float
    public var quantizedFrames: Data

    public init(
        version: Int = AcousticThemeSignature.currentVersion,
        label: String,
        sampleRate: Int,
        frameLength: Int,
        hopLength: Int,
        bandCount: Int,
        frameCount: Int,
        durationMs: Int,
        scale: Float,
        quantizedFrames: Data
    ) {
        self.version = version
        self.label = label
        self.sampleRate = sampleRate
        self.frameLength = frameLength
        self.hopLength = hopLength
        self.bandCount = bandCount
        self.frameCount = frameCount
        self.durationMs = durationMs
        self.scale = scale
        self.quantizedFrames = quantizedFrames
    }

    /// Dequantized `frameCount × bandCount` descriptor matrix.
    public func descriptorFrames() -> [Float] {
        quantizedFrames.map { Float(Int8(bitPattern: $0)) * scale }
    }
}

public struct AcousticThemeMatch: Codable, Hashable, Sendable {
    public var label: String
    public var startMs: Int
    public var endMs: Int
    /// Normalized cross-correlation of the descriptor window, clamped to `0...1`.
    public var confidence: Double

    public init(label: String, startMs: Int, endMs: Int, confidence: Double) {
        self.label = label
        self.startMs = startMs
        self.endMs = endMs
        self.confidence = confidence
    }
}

/// Native `vDSP` OP/ED theme fingerprinting for multi-cour matching over 16 kHz mono `Float` PCM.
public enum AcousticThemeFingerprint {
    public static let sampleRate = 16_000
    /// 128 ms Hann-windowed DFT frames with a 64 ms hop.
    public static let frameLength = 2048
    public static let hopLength = 1024
    public static let bandCount = 24
    public static let defaultThreshold = 0.5

    static let minFrequency: Double = 150
    static let maxFrequency: Double = 7_600
    /// Power floor (about −80 dBFS for a sine) so near-silence produces no descriptor motion.
    static let energyFloor: Float = 1e-3
    static let cancellationStride = 512
    /// Deltas span two hops so sub-hop misalignment between releases blurs less of each onset.
    static let deltaSpan = 2

    public enum FingerprintError: Error, Equatable, Sendable {
        case unsupportedSampleRate(Int)
        case tooShort
        case silent
        case incompatibleSignature
        case transformUnavailable
    }

    /// Fingerprints one isolated theme (for example an OP marked by its chapter).
    @concurrent
    public static func makeSignature(
        label: String,
        samples: [Float],
        sampleRate: Int = AcousticThemeFingerprint.sampleRate
    ) async throws -> AcousticThemeSignature {
        guard sampleRate == Self.sampleRate else { throw FingerprintError.unsupportedSampleRate(sampleRate) }
        let (frames, count) = try descriptors(samples)
        let peak = vDSP.maximumMagnitude(frames)
        guard peak > 0 else { throw FingerprintError.silent }
        let scale = peak / 127
        let quantized = Data(frames.map { UInt8(bitPattern: Int8(max(-127, min(127, ($0 / scale).rounded())))) })
        return AcousticThemeSignature(
            label: label,
            sampleRate: sampleRate,
            frameLength: frameLength,
            hopLength: hopLength,
            bandCount: bandCount,
            frameCount: count,
            durationMs: samples.count * 1000 / sampleRate,
            scale: scale,
            quantizedFrames: quantized
        )
    }

    /// Slides `signature` across `samples` and returns the best normalized cross-correlation hit
    /// at or above `threshold`, or nil when the theme is absent.
    @concurrent
    public static func match(
        signature: AcousticThemeSignature,
        in samples: [Float],
        sampleRate: Int = AcousticThemeFingerprint.sampleRate,
        threshold: Double = AcousticThemeFingerprint.defaultThreshold
    ) async throws -> AcousticThemeMatch? {
        guard sampleRate == Self.sampleRate else { throw FingerprintError.unsupportedSampleRate(sampleRate) }
        guard signature.sampleRate == sampleRate,
              signature.frameLength == frameLength,
              signature.hopLength == hopLength,
              signature.bandCount == bandCount,
              signature.frameCount > 0,
              signature.quantizedFrames.count == signature.frameCount * bandCount
        else { throw FingerprintError.incompatibleSignature }

        let needle = signature.descriptorFrames()
        let needleNorm = Double(vDSP.sumOfSquares(needle)).squareRoot()
        guard needleNorm > 0 else { throw FingerprintError.silent }
        guard samples.count >= frameLength + deltaSpan * hopLength else { return nil }
        let (haystack, count) = try descriptors(samples)
        let span = signature.frameCount
        guard count >= span else { return nil }

        // Prefix sums of per-frame energy give each window's norm in O(1).
        var prefix = [Double](repeating: 0, count: count + 1)
        for frame in 0..<count {
            let row = haystack[(frame * bandCount)..<((frame + 1) * bandCount)]
            prefix[frame + 1] = prefix[frame] + Double(vDSP.sumOfSquares(row))
        }

        var bestScore = -Double.infinity
        var bestOffset = 0
        let windowLength = span * bandCount
        for offset in 0...(count - span) {
            if offset % cancellationStride == 0 { try Task.checkCancellation() }
            let energy = prefix[offset + span] - prefix[offset]
            guard energy > 0 else { continue }
            let start = offset * bandCount
            let dot = Double(vDSP.dot(haystack[start..<(start + windowLength)], needle))
            let score = dot / (needleNorm * energy.squareRoot())
            if score > bestScore {
                bestScore = score
                bestOffset = offset
            }
        }
        let confidence = min(1, max(0, bestScore))
        guard confidence >= threshold else { return nil }
        let startMs = bestOffset * hopLength * 1000 / sampleRate
        let totalMs = samples.count * 1000 / sampleRate
        return AcousticThemeMatch(
            label: signature.label,
            startMs: startMs,
            endMs: min(totalMs, startMs + signature.durationMs),
            confidence: confidence
        )
    }

    // MARK: - Descriptors

    /// Row-major `(frames − deltaSpan) × bandCount` deltas of compressed band energy.
    static func descriptors(_ samples: [Float]) throws -> (frames: [Float], count: Int) {
        guard samples.count >= frameLength + deltaSpan * hopLength else { throw FingerprintError.tooShort }
        let frameCount = 1 + (samples.count - frameLength) / hopLength
        let half = frameLength / 2
        guard let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(frameLength), .FORWARD) else {
            throw FingerprintError.transformUnavailable
        }
        defer { vDSP_DFT_DestroySetup(setup) }

        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: frameLength, isHalfWindow: false)
        let bands = bandBins(half: half)
        let zeros = [Float](repeating: 0, count: frameLength)
        var windowed = [Float](repeating: 0, count: frameLength)
        var outReal = [Float](repeating: 0, count: frameLength)
        var outImag = [Float](repeating: 0, count: frameLength)
        var power = [Float](repeating: 0, count: half)
        var bandEnergy = [Float](repeating: 0, count: frameCount * bandCount)

        for frame in 0..<frameCount {
            if frame % cancellationStride == 0 { try Task.checkCancellation() }
            let start = frame * hopLength
            vDSP.multiply(samples[start..<(start + frameLength)], window, result: &windowed)
            windowed.withUnsafeBufferPointer { inReal in
                zeros.withUnsafeBufferPointer { inImag in
                    outReal.withUnsafeMutableBufferPointer { re in
                        outImag.withUnsafeMutableBufferPointer { im in
                            power.withUnsafeMutableBufferPointer { pw in
                                vDSP_DFT_Execute(setup, inReal.baseAddress!, inImag.baseAddress!, re.baseAddress!, im.baseAddress!)
                                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                                vDSP_zvmags(&split, 1, pw.baseAddress!, 1, vDSP_Length(half))
                            }
                        }
                    }
                }
            }
            for (band, bins) in bands.enumerated() {
                bandEnergy[frame * bandCount + band] = pow(max(vDSP.sum(power[bins]), energyFloor), 1.0 / 6.0)
            }
        }

        let deltaCount = frameCount - deltaSpan
        let deltas = vDSP.subtract(bandEnergy[(deltaSpan * bandCount)...], bandEnergy[..<(deltaCount * bandCount)])
        return (deltas, deltaCount)
    }

    /// Log-spaced, non-empty DFT bin ranges for each band.
    static func bandBins(half: Int) -> [Range<Int>] {
        let binHz = Double(sampleRate) / Double(frameLength)
        let ratio = maxFrequency / minFrequency
        var edges = (0...bandCount).map { index -> Int in
            let hz = minFrequency * pow(ratio, Double(index) / Double(bandCount))
            return min(half, Int((hz / binHz).rounded()))
        }
        for index in 1..<edges.count where edges[index] <= edges[index - 1] {
            edges[index] = min(half, edges[index - 1] + 1)
        }
        return (0..<bandCount).map { edges[$0]..<max(edges[$0] + 1, edges[$0 + 1]) }
    }
}
