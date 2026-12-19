import CoreGraphics
import Foundation
import ImageIO
import MultiLockOnSystemKit
import Testing

@Suite("S-015 BoundaryRefiner & TemporalMedianCompositor")
struct Stage1RefinementTests {
    @Test("Binary search narrows a coarse 4 fps bracket (±250 ms) to exact single-frame precision in <= 4 probes")
    func binarySearchBoundaryPrecisionAndProbeBudget() async {
        let fps = 24.0
        // True subtitle spans exact frames 17...49 (708 ms ... 2042 ms)
        let trueStartFrame = 17
        let trueEndFrame = 49
        let trueStartMs = BoundaryRefiner.ms(forFrame: trueStartFrame, fps: fps) // 708 ms
        let trueEndMs = BoundaryRefiner.ms(forFrame: trueEndFrame, fps: fps)     // 2042 ms

        // Coarse 4 fps scan saw empty at 500 ms (frame 12) and present at 750 ms (frame 18)
        let startResult = await BoundaryRefiner.refineStart(
            lowMs: 500,
            highMs: 750,
            fps: fps,
            maxProbes: 4
        ) { tsMs in
            let f = BoundaryRefiner.frameIndex(forMs: tsMs, fps: fps)
            return f >= trueStartFrame && f < trueEndFrame
        }
        #expect(startResult.probeCount <= 4)
        #expect(startResult.timestampMs == trueStartMs)

        // Coarse 4 fps scan saw present at 2000 ms (frame 48) and absent at 2250 ms (frame 54)
        let endResult = await BoundaryRefiner.refineEnd(
            lowMs: 2000,
            highMs: 2250,
            fps: fps,
            maxProbes: 4
        ) { tsMs in
            let f = BoundaryRefiner.frameIndex(forMs: tsMs, fps: fps)
            return f >= trueStartFrame && f < trueEndFrame
        }
        #expect(endResult.probeCount <= 4)
        #expect(endResult.timestampMs == trueEndMs)
    }

    @Test("Temporal median suppresses moving-background variance while keeping static RGB subtitle pixels crisp")
    func temporalMedianReducesBackgroundNoiseAndPreservesColor() throws {
        let width = 40
        let height = 20
        let bytesPerFrame = width * height * 4

        // Build 5 synthetic RGB frames:
        // - Background has moving bright diagonal noise stripes across frames
        // - Static golden-yellow subtitle bar across middle row (y = 8..11, x = 10..29): R=250, G=210, B=40
        func makeFrame(stripeX: Int) -> Data {
            var bytes = [UInt8](repeating: 255, count: bytesPerFrame)
            for y in 0..<height {
                for x in 0..<width {
                    let o = (y * width + x) * 4
                    // Base dark blue background + moving bright stripe outlier in only 1 of 5 frames per pixel
                    let isMovingStripe = abs(x - stripeX) <= 2
                    bytes[o] = isMovingStripe ? 240 : 20
                    bytes[o + 1] = isMovingStripe ? 60 : 30
                    bytes[o + 2] = isMovingStripe ? 220 : 50
                    bytes[o + 3] = 255

                    // Static colored subtitle text region
                    if y >= 8 && y <= 11 && x >= 10 && x <= 29 {
                        bytes[o] = 250
                        bytes[o + 1] = 210
                        bytes[o + 2] = 40
                    }
                }
            }
            return Data(bytes)
        }

        let frames = [4, 12, 20, 28, 36].map { makeFrame(stripeX: $0) }
        let result = try #require(TemporalMedianCompositor.composite(rgbaFrames: frames, width: width, height: height))

        #expect(result.strategy == .temporalMedian)
        #expect(result.sourceFrameCount == 5)
        #expect(result.motionScore > 3.0)

        // Verify moving stripe at x=4, y=2 (bright magenta in frame 0 only) was suppressed back to dark background!
        let bgOffset = (2 * width + 4) * 4
        #expect(result.rgbaData[bgOffset] == 20)
        #expect(result.rgbaData[bgOffset + 1] == 30)
        #expect(result.rgbaData[bgOffset + 2] == 50)

        // Verify static golden-yellow RGB subtitle pixels remain 100% crisp & full-color (no binarization)!
        let textOffset = (10 * width + 15) * 4
        #expect(result.rgbaData[textOffset] == 250)
        #expect(result.rgbaData[textOffset + 1] == 210)
        #expect(result.rgbaData[textOffset + 2] == 40)

        // Verify saving full-color lossless RGB PNG inside Cache/<jobID>/stage1/crops/
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-crop-save-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()
        let savedURL = try TemporalMedianCompositor.saveCropPNG(
            result.image,
            filename: "cue_0001.png",
            jobUID: jobUID,
            cacheManager: cache
        )
        #expect(savedURL.path.contains("/Cache/\(jobUID.uuidString)/stage1/crops/cue_0001.png"))
        let savedData = try Data(contentsOf: savedURL)
        #expect(savedData.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    }

    @Test("Falls back to highest-Laplacian-variance sharpest frame when motion is minimal or cue is very short")
    func sharpestLaplacianFallback() throws {
        let width = 32
        let height = 16
        let bytesPerFrame = width * height * 4

        // Blurry flat frame vs sharp high-contrast edge frame (zero inter-frame motion across short 2-frame cue)
        let blurry = Data(repeating: 120, count: bytesPerFrame)
        var sharpBytes = [UInt8](repeating: 20, count: bytesPerFrame)
        for y in 4..<12 {
            for x in 6..<26 {
                let o = (y * width + x) * 4
                sharpBytes[o] = 250
                sharpBytes[o + 1] = 250
                sharpBytes[o + 2] = 250
                sharpBytes[o + 3] = 255
            }
        }
        let sharp = Data(sharpBytes)

        let blurryVar = TemporalMedianCompositor.laplacianVariance(rgba: blurry, width: width, height: height)
        let sharpVar = TemporalMedianCompositor.laplacianVariance(rgba: sharp, width: width, height: height)
        #expect(sharpVar > blurryVar * 10.0)

        // Short cue (< 3 frames) selects sharpest frame
        let shortResult = try #require(TemporalMedianCompositor.composite(rgbaFrames: [blurry, sharp], width: width, height: height))
        #expect(shortResult.strategy == .sharpestFallback)
        let centerOffset = (8 * width + 16) * 4
        #expect(shortResult.rgbaData[centerOffset] == 250)

        // 3 identical static frames (zero motion) also use sharpestFallback cleanly
        let staticResult = try #require(TemporalMedianCompositor.composite(rgbaFrames: [sharp, sharp, sharp], width: width, height: height))
        #expect(staticResult.strategy == .sharpestFallback)
        #expect(staticResult.motionScore < 0.01)
    }

    @Test("CueClusterer preserves tight 1-step start and end brackets across short blank gaps")
    func tightBracketsAcrossShortBlankGaps() {
        let samples: [Stage1FrameSample] = [
            Stage1FrameSample(frameIndex: 0, timestampMs: 0, rawText: ""),
            Stage1FrameSample(frameIndex: 1, timestampMs: 250, rawText: ""),
            Stage1FrameSample(frameIndex: 2, timestampMs: 500, rawText: "Line One"),
            Stage1FrameSample(frameIndex: 3, timestampMs: 750, rawText: "Line One"),
            Stage1FrameSample(frameIndex: 4, timestampMs: 1000, rawText: ""),
            Stage1FrameSample(frameIndex: 5, timestampMs: 1250, rawText: ""),
            Stage1FrameSample(frameIndex: 6, timestampMs: 1500, rawText: "Line Two"),
            Stage1FrameSample(frameIndex: 7, timestampMs: 1750, rawText: "Line Two"),
            Stage1FrameSample(frameIndex: 8, timestampMs: 2000, rawText: ""),
        ]

        let cues = CueClusterer.cluster(
            samples: samples,
            similarityThreshold: 0.85,
            maxMergeGapMs: 500,
            stepIntervalMs: 250
        )

        #expect(cues.count == 2)
        #expect(cues[0].startBracketLowMs == 250)
        #expect(cues[0].startMs == 500)
        #expect(cues[0].endBracketHighMs == 1000)

        #expect(cues[1].startBracketLowMs == 1250)
        #expect(cues[1].startMs == 1500)
        #expect(cues[1].endBracketHighMs == 2000)
    }
}
