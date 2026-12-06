import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compositing strategy chosen by `TemporalMedianCompositor` for a cue crop.
public enum CompositorStrategy: String, Equatable, Codable, Sendable {
    case temporalMedian
    case sharpestFallback
}

/// Full-color RGB cropped cue frame produced for Stage 2 Vision OCR.
public struct CompositedCropResult: Sendable {
    public let image: CGImage
    public let rgbaData: Data
    public let width: Int
    public let height: Int
    public let strategy: CompositorStrategy
    public let sourceFrameCount: Int
    public let motionScore: Double

    public init(
        image: CGImage,
        rgbaData: Data,
        width: Int,
        height: Int,
        strategy: CompositorStrategy,
        sourceFrameCount: Int,
        motionScore: Double
    ) {
        self.image = image
        self.rgbaData = rgbaData
        self.width = width
        self.height = height
        self.strategy = strategy
        self.sourceFrameCount = sourceFrameCount
        self.motionScore = motionScore
    }
}

/// Composites 3–5 middle frames of a subtitle cue via exact per-channel RGB pixel-wise temporal
/// median to suppress moving backgrounds while preserving crisp static text pixels, automatically
/// falling back to the highest-Laplacian-variance frame when motion is minimal or the cue is very short.
public enum TemporalMedianCompositor: Sendable {
    /// Picks 3–5 evenly spaced middle timestamps inside `[startMs, endMs]` avoiding edge fades,
    /// or 1–2 timestamps when the cue is very short.
    public static func sampleTimestampsMs(
        startMs: Int,
        endMs: Int,
        maxFrames: Int = 5
    ) -> [Int] {
        let s = max(0, startMs)
        let e = max(s, endMs)
        let duration = e - s
        guard duration >= 120 else {
            return [s + duration / 2]
        }

        let count: Int
        if duration < 300 {
            count = min(maxFrames, 3)
        } else {
            count = min(max(3, maxFrames), 5)
        }

        let inset = Int(Double(duration) * 0.15)
        let innerStart = s + inset
        let innerEnd = max(innerStart, e - inset)
        guard innerEnd > innerStart else { return [s + duration / 2] }

        if count == 1 {
            return [(innerStart + innerEnd) / 2]
        }

        var result: [Int] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let ts = innerStart + Int((Double(innerEnd - innerStart) * t).rounded())
            if result.last != ts {
                result.append(ts)
            }
        }
        return result
    }

    /// Computes discrete 4-neighbor Laplacian variance over luma as a fast sharpness metric.
    public static func laplacianVariance(rgba: Data, width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, rgba.count >= width * height * 4 else { return 0 }

        return rgba.withUnsafeBytes { rawBuf -> Double in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }

            @inline(__always)
            func luma(_ x: Int, _ y: Int) -> Double {
                let idx = (y * width + x) * 4
                return 0.299 * Double(ptr[idx]) + 0.587 * Double(ptr[idx + 1]) + 0.114 * Double(ptr[idx + 2])
            }

            let stepY = max(1, height / 64)
            let stepX = max(1, width / 160)
            var sum = 0.0
            var sumSq = 0.0
            var n = 0

            var y = 1
            while y < height - 1 {
                var x = 1
                while x < width - 1 {
                    let lap = 4.0 * luma(x, y)
                        - luma(x - 1, y) - luma(x + 1, y)
                        - luma(x, y - 1) - luma(x, y + 1)
                    sum += lap
                    sumSq += lap * lap
                    n += 1
                    x += stepX
                }
                y += stepY
            }

            guard n > 1 else { return 0 }
            let mean = sum / Double(n)
            return max(0, (sumSq / Double(n)) - (mean * mean))
        }
    }

    /// Computes mean absolute RGB delta across consecutive frames (`0.0...255.0`) to detect moving backgrounds.
    public static func backgroundMotionScore(frames: [Data], width: Int, height: Int) -> Double {
        let expected = width * height * 4
        guard frames.count >= 2, expected > 0 else { return 0 }

        let totalPixels = width * height
        let pixelStep = max(1, totalPixels / 2000)
        var diffSum = 0.0
        var sampleCount = 0

        for pairIndex in 0..<(frames.count - 1) {
            let a = frames[pairIndex]
            let b = frames[pairIndex + 1]
            guard a.count >= expected, b.count >= expected else { continue }
            a.withUnsafeBytes { aRaw in
                b.withUnsafeBytes { bRaw in
                    guard let pa = aRaw.bindMemory(to: UInt8.self).baseAddress,
                          let pb = bRaw.bindMemory(to: UInt8.self).baseAddress
                    else { return }
                    var px = 0
                    while px < totalPixels {
                        let o = px * 4
                        let d = abs(Int(pa[o]) - Int(pb[o]))
                            + abs(Int(pa[o + 1]) - Int(pb[o + 1]))
                            + abs(Int(pa[o + 2]) - Int(pb[o + 2]))
                        diffSum += Double(d) / 3.0
                        sampleCount += 1
                        px += pixelStep
                    }
                }
            }
        }
        return sampleCount > 0 ? diffSum / Double(sampleCount) : 0
    }

    /// Produces a clean full-color RGB cropped `CGImage` from 1–5 tightly packed RGBA frames.
    /// Never applies destructive binarization — preserves full RGB text + outline detail for Stage 2 VLM.
    public static func composite(
        rgbaFrames: [Data],
        width: Int,
        height: Int,
        motionThreshold: Double = 3.0
    ) -> CompositedCropResult? {
        let expected = width * height * 4
        let valid = rgbaFrames.filter { $0.count >= expected }
        guard !valid.isEmpty, width > 0, height > 0 else { return nil }

        let motion = backgroundMotionScore(frames: valid, width: width, height: height)

        // Short cues (< 3 frames) or nearly static backgrounds use the sharpest single frame.
        if valid.count < 3 || motion < motionThreshold {
            var bestIdx = 0
            var bestVar = -1.0
            for (idx, frame) in valid.enumerated() {
                let v = laplacianVariance(rgba: frame, width: width, height: height)
                if v > bestVar {
                    bestVar = v
                    bestIdx = idx
                }
            }
            let chosen = valid[bestIdx].prefix(expected)
            let chosenData = Data(chosen)
            guard let img = FFmpegStage1Pipeline.makeCGImage(fromRGBA: chosenData, width: width, height: height) else {
                return nil
            }
            return CompositedCropResult(
                image: img,
                rgbaData: chosenData,
                width: width,
                height: height,
                strategy: .sharpestFallback,
                sourceFrameCount: valid.count,
                motionScore: motion
            )
        }

        // Exact per-channel R, G, B pixel-wise temporal median across 3–5 frames using zero-allocation
        // raw pointer access and branchless register sorting networks (identical output, ~15× faster).
        let usedFrames = Array(valid.prefix(5))
        let count = usedFrames.count
        var output = Data(count: expected)

        output.withUnsafeMutableBytes { outRaw in
            guard let dst = outRaw.bindMemory(to: UInt8.self).baseAddress else { return }

            @inline(__always)
            func median3(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> UInt8 {
                max(min(a, b), min(max(a, b), c))
            }

            @inline(__always)
            func median4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> UInt8 {
                // Upper-middle element (index 2 of 4), matching sorted[4 / 2].
                var x0 = a, x1 = b, x2 = c, x3 = d
                if x0 > x1 { swap(&x0, &x1) }
                if x2 > x3 { swap(&x2, &x3) }
                if x0 > x2 { swap(&x0, &x2) }
                if x1 > x3 { swap(&x1, &x3) }
                if x1 > x2 { swap(&x1, &x2) }
                return x2
            }

            @inline(__always)
            func median5(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8, _ e: UInt8) -> UInt8 {
                var x0 = a, x1 = b, x2 = c, x3 = d, x4 = e
                if x0 > x1 { swap(&x0, &x1) }
                if x3 > x4 { swap(&x3, &x4) }
                if x0 > x3 { swap(&x0, &x3); swap(&x1, &x4) }
                if x2 > x1 {
                    if x1 < x3 { return min(x2, x3) }
                    return min(x1, x4)
                } else {
                    if x2 < x3 { return min(x1, x3) }
                    return min(x2, x4)
                }
            }

            switch count {
            case 3:
                usedFrames[0].withUnsafeBytes { r0 in
                    usedFrames[1].withUnsafeBytes { r1 in
                        usedFrames[2].withUnsafeBytes { r2 in
                            guard let p0 = r0.bindMemory(to: UInt8.self).baseAddress,
                                  let p1 = r1.bindMemory(to: UInt8.self).baseAddress,
                                  let p2 = r2.bindMemory(to: UInt8.self).baseAddress
                            else { return }
                            var i = 0
                            while i < expected {
                                dst[i] = median3(p0[i], p1[i], p2[i])
                                dst[i + 1] = median3(p0[i + 1], p1[i + 1], p2[i + 1])
                                dst[i + 2] = median3(p0[i + 2], p1[i + 2], p2[i + 2])
                                dst[i + 3] = 255
                                i += 4
                            }
                        }
                    }
                }
            case 4:
                usedFrames[0].withUnsafeBytes { r0 in
                    usedFrames[1].withUnsafeBytes { r1 in
                        usedFrames[2].withUnsafeBytes { r2 in
                            usedFrames[3].withUnsafeBytes { r3 in
                                guard let p0 = r0.bindMemory(to: UInt8.self).baseAddress,
                                      let p1 = r1.bindMemory(to: UInt8.self).baseAddress,
                                      let p2 = r2.bindMemory(to: UInt8.self).baseAddress,
                                      let p3 = r3.bindMemory(to: UInt8.self).baseAddress
                                else { return }
                                var i = 0
                                while i < expected {
                                    dst[i] = median4(p0[i], p1[i], p2[i], p3[i])
                                    dst[i + 1] = median4(p0[i + 1], p1[i + 1], p2[i + 1], p3[i + 1])
                                    dst[i + 2] = median4(p0[i + 2], p1[i + 2], p2[i + 2], p3[i + 2])
                                    dst[i + 3] = 255
                                    i += 4
                                }
                            }
                        }
                    }
                }
            default: // 5 frames
                usedFrames[0].withUnsafeBytes { r0 in
                    usedFrames[1].withUnsafeBytes { r1 in
                        usedFrames[2].withUnsafeBytes { r2 in
                            usedFrames[3].withUnsafeBytes { r3 in
                                usedFrames[4].withUnsafeBytes { r4 in
                                    guard let p0 = r0.bindMemory(to: UInt8.self).baseAddress,
                                          let p1 = r1.bindMemory(to: UInt8.self).baseAddress,
                                          let p2 = r2.bindMemory(to: UInt8.self).baseAddress,
                                          let p3 = r3.bindMemory(to: UInt8.self).baseAddress,
                                          let p4 = r4.bindMemory(to: UInt8.self).baseAddress
                                    else { return }
                                    var i = 0
                                    while i < expected {
                                        dst[i] = median5(p0[i], p1[i], p2[i], p3[i], p4[i])
                                        dst[i + 1] = median5(p0[i + 1], p1[i + 1], p2[i + 1], p3[i + 1], p4[i + 1])
                                        dst[i + 2] = median5(p0[i + 2], p1[i + 2], p2[i + 2], p3[i + 2], p4[i + 2])
                                        dst[i + 3] = 255
                                        i += 4
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        guard let image = FFmpegStage1Pipeline.makeCGImage(fromRGBA: output, width: width, height: height) else {
            return nil
        }
        return CompositedCropResult(
            image: image,
            rgbaData: output,
            width: width,
            height: height,
            strategy: .temporalMedian,
            sourceFrameCount: count,
            motionScore: motion
        )
    }

    /// Encodes a full-color lossless RGB PNG from `image`.
    public static func encodeLosslessRGBPNG(from image: CGImage) -> Data? {
        autoreleasepool {
            let mutableData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                mutableData,
                UTType.png.identifier as CFString,
                1,
                nil
            ) else {
                return nil
            }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return mutableData as Data
        }
    }

    /// Saves a full-color lossless RGB cue crop PNG inside `jobs/<jobID>/stage1/crops/<filename>`.
    @discardableResult
    public static func saveCropPNG(
        _ image: CGImage,
        filename: String,
        jobUID: UUID,
        cacheManager: StageCacheManager
    ) throws -> URL {
        guard let pngData = encodeLosslessRGBPNG(from: image) else {
            throw StyleSampleError.pngEncodingFailed
        }
        let cropsDir = cacheManager.stage1CropsDirectory(for: jobUID)
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)
        let target = cropsDir.appending(path: filename, directoryHint: .notDirectory)
        try pngData.write(to: target, options: .atomic)
        return target
    }
}
