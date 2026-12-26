import Accelerate
import CoreGraphics
import Foundation

// MARK: - 12-6b vDSP STFT Spectrogram

/// Column-major log-magnitude spectrogram of a padded PCM window. Intensities are `0...255`
/// (`0` = the `-dynamicRangeDB` floor, `255` = full-scale sine), bin `0` is DC (drawn at the bottom).
public final class SpectrogramFrame: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let startMs: Int
    public let hopMs: Double
    public let columnCount: Int
    public let binCount: Int
    public let binHz: Double
    public let intensities: [UInt8]

    public init(startMs: Int, hopMs: Double, columnCount: Int, binCount: Int, binHz: Double, intensities: [UInt8]) {
        self.startMs = startMs
        self.hopMs = hopMs
        self.columnCount = columnCount
        self.binCount = binCount
        self.binHz = binHz
        self.intensities = intensities
    }

    public static func == (lhs: SpectrogramFrame, rhs: SpectrogramFrame) -> Bool { lhs.id == rhs.id }

    /// End of the last column on the video timeline.
    public var endMs: Int { startMs + Int((Double(columnCount) * hopMs).rounded()) }

    public func intensity(column: Int, bin: Int) -> UInt8 {
        guard column >= 0, column < columnCount, bin >= 0, bin < binCount else { return 0 }
        return intensities[column * binCount + bin]
    }

    /// Strongest bin in a column (tests and diagnostics).
    public func peakBin(column: Int) -> Int {
        guard column >= 0, column < columnCount, binCount > 0 else { return 0 }
        let base = column * binCount
        var best = 0
        for bin in 1..<binCount where intensities[base + bin] > intensities[base + best] { best = bin }
        return best
    }
}

/// Deterministic, cancellable short-time Fourier transform built on `vDSP_DFT_zop` + Hann window.
public enum AudioSpectrogram {
    public static let defaultFFTSize = 512
    public static let defaultHopMs: Double = 5
    /// Vocal fundamentals through sibilants.
    public static let defaultMaxFrequencyHz: Double = 8_000
    public static let speechFloorHz = 80.0
    public static let floorDB: Float = -72
    public static let ceilingDB: Float = -5
    public static let dynamicRangeDB = ceilingDB - floorDB

    /// More vertical space for vowels and transitions, retaining the upper consonant band.
    public static func frequency(at fraction: Double, upperHz: Double = defaultMaxFrequencyHz) -> Double {
        let t = min(1, max(0, fraction))
        return speechFloorHz + (upperHz - speechFloorHz) * t * (0.5 + 0.5 * t)
    }

    public static func compute(
        samples: [Float],
        sampleRate: Int,
        startMs: Int,
        fftSize: Int = defaultFFTSize,
        hopMs: Double = defaultHopMs,
        maxFrequencyHz: Double = defaultMaxFrequencyHz
    ) throws -> SpectrogramFrame {
        try Task.checkCancellation()
        let n = max(16, fftSize)
        let binHz = Double(max(1, sampleRate)) / Double(n)
        let binCount = min(n / 2, Int((min(defaultMaxFrequencyHz, max(0, maxFrequencyHz)) / binHz).rounded(.down))) + 1
        let hop = max(1, Int((Double(sampleRate) * hopMs / 1000).rounded()))
        let effectiveHopMs = Double(hop) * 1000 / Double(max(1, sampleRate))
        let columnCount = samples.isEmpty || sampleRate <= 0 ? 0 : (samples.count + hop - 1) / hop
        guard columnCount > 0,
              let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD)
        else {
            return SpectrogramFrame(startMs: startMs, hopMs: effectiveHopMs, columnCount: 0, binCount: binCount,
                                    binHz: binHz, intensities: [])
        }
        defer { vDSP_DFT_DestroySetup(setup) }

        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        // A full-scale sine peaks at |X| = sum(window) / 2 in its bin.
        let reference = max(Float.leastNormalMagnitude, (vDSP.sum(window) / 2) * (vDSP.sum(window) / 2))
        let range = dynamicRangeDB
        var inReal = [Float](repeating: 0, count: n)
        let inImag = [Float](repeating: 0, count: n)
        var outReal = [Float](repeating: 0, count: n)
        var outImag = [Float](repeating: 0, count: n)
        var intensities = [UInt8](repeating: 0, count: columnCount * binCount)

        for column in 0..<columnCount {
            if column % 64 == 0 { try Task.checkCancellation() }
            let center = column * hop + hop / 2
            let first = center - n / 2
            for i in 0..<n {
                let s = first + i
                inReal[i] = s >= 0 && s < samples.count ? samples[s] * window[i] : 0
            }
            inReal.withUnsafeBufferPointer { ir in
                inImag.withUnsafeBufferPointer { ii in
                    outReal.withUnsafeMutableBufferPointer { or in
                        outImag.withUnsafeMutableBufferPointer { oi in
                            vDSP_DFT_Execute(setup, ir.baseAddress!, ii.baseAddress!, or.baseAddress!, oi.baseAddress!)
                        }
                    }
                }
            }
            let base = column * binCount
            for bin in 0..<binCount {
                let power = outReal[bin] * outReal[bin] + outImag[bin] * outImag[bin]
                let db = 10 * log10(power / reference + 1e-12)
                let normalized = Double(bin) * binHz < speechFloorHz ? 0 : min(1, max(0, (db - floorDB) / range))
                intensities[base + bin] = UInt8((normalized * 255).rounded())
            }
        }
        return SpectrogramFrame(startMs: startMs, hopMs: effectiveHopMs, columnCount: columnCount,
                                binCount: binCount, binHz: binHz, intensities: intensities)
    }
}

// MARK: - Heatmap Image

/// One heatmap stop in sRGB `0...1`. The app resolves DesignKit tokens into these, so the Kit
/// never names a color itself.
public struct SpectrogramColorStop: Hashable, Sendable {
    public var position: Float
    public var red: Float
    public var green: Float
    public var blue: Float
    public var alpha: Float

    public init(position: Float, red: Float, green: Float, blue: Float, alpha: Float) {
        self.position = position
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public enum SpectrogramImageRenderer {
    /// A `256`-entry premultiplied RGBA lookup with the visual boost baked in.
    public static func lookupTable(stops: [SpectrogramColorStop], boost: Double) -> [UInt32] {
        let sorted = stops.sorted { $0.position < $1.position }
        return (0..<256).map { level in
            let raw = Float(level) / 255
            let value = WaveformVisualBoost.spectrogramIntensity(raw, boost: boost, dynamicRangeDB: AudioSpectrogram.dynamicRangeDB)
            let (r, g, b, a) = interpolate(sorted, at: value)
            let pr = UInt32((r * a * 255).rounded())
            let pg = UInt32((g * a * 255).rounded())
            let pb = UInt32((b * a * 255).rounded())
            let pa = UInt32((a * 255).rounded())
            // RGBA bytes in memory order (little-endian UInt32).
            return pr | (pg << 8) | (pb << 16) | (pa << 24)
        }
    }

    /// Full-frame image (`columnCount × binCount`, low frequencies at the bottom). Callers place it on
    /// the shared viewport transform, so zoom and pan never re-render it.
    public static func makeImage(
        frame: SpectrogramFrame,
        stops: [SpectrogramColorStop],
        boost: Double
    ) -> CGImage? {
        let width = frame.columnCount
        let height = frame.binCount
        guard width > 0, height > 0, stops.count >= 2,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let lut = lookupTable(stops: stops, boost: boost)
        let high = Double(height - 1) * frame.binHz
        let bins = (0..<height).map { row in
            guard high > AudioSpectrogram.speechFloorHz else { return row }
            let hz = AudioSpectrogram.frequency(at: Double(row) / Double(height - 1), upperHz: high)
            return min(height - 1, Int((hz / frame.binHz).rounded()))
        }
        var pixels = [UInt32](repeating: 0, count: width * height)
        frame.intensities.withUnsafeBufferPointer { source in
            for column in 0..<width {
                let base = column * height
                for bin in 0..<height {
                    pixels[(height - 1 - bin) * width + column] = lut[Int(source[base + bins[bin]])]
                }
            }
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    static func interpolate(_ stops: [SpectrogramColorStop], at value: Float) -> (Float, Float, Float, Float) {
        guard let first = stops.first, let last = stops.last else { return (0, 0, 0, 0) }
        if value <= first.position { return (first.red, first.green, first.blue, first.alpha) }
        if value >= last.position { return (last.red, last.green, last.blue, last.alpha) }
        for (lower, upper) in zip(stops, stops.dropFirst()) where value <= upper.position {
            let span = max(Float.ulpOfOne, upper.position - lower.position)
            let t = (value - lower.position) / span
            return (
                lower.red + (upper.red - lower.red) * t,
                lower.green + (upper.green - lower.green) * t,
                lower.blue + (upper.blue - lower.blue) * t,
                lower.alpha + (upper.alpha - lower.alpha) * t
            )
        }
        return (last.red, last.green, last.blue, last.alpha)
    }
}
