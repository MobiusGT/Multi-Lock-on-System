import CoreGraphics
import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("Stage 1 EdgeClipDetector, CueClusterer & FFmpegStage1Pipeline")
struct EdgeClipAndClustererTests {
    @Test("Detects text touching crop edges while ignoring text merely abutting a red Exclusion Mask")
    func edgeProximityAndMaskAbutment() {
        let zone = NormalizedRect(x: 0.10, y: 0.75, width: 0.80, height: 0.16)

        // Centered text safely inside margins -> not clipped
        let centered = NormalizedTextBox(x: 0.20, y: 0.30, width: 0.60, height: 0.40)
        #expect(!EdgeClipDetector.detectClippedEdges(textBoxes: [centered], activeZone: zone, exclusionMasks: []).isClipped)

        // Text touching top and right margins -> flags both .top and .right
        let topRightClip = NormalizedTextBox(x: 0.35, y: 0.01, width: 0.64, height: 0.50)
        let report = EdgeClipDetector.detectClippedEdges(
            textBoxes: [topRightClip],
            activeZone: zone,
            exclusionMasks: [],
            margin: 0.025
        )
        #expect(report.isClipped)
        #expect(report.touchedEdges == [.top, .right])

        // Vision bottom-left bounding box near top of frame (origin.y = 0.70, height = 0.29 -> topY = 0.01)
        let visionBox = NormalizedTextBox.fromVisionBoundingBox(CGRect(x: 0.15, y: 0.70, width: 0.70, height: 0.29))
        #expect(abs(visionBox.y - 0.01) < 1e-6)
        let visionReport = EdgeClipDetector.detectClippedEdges(
            textBoxes: [visionBox],
            activeZone: zone,
            exclusionMasks: []
        )
        #expect(visionReport.touchedEdges == [.top])

        // Text touching right edge ONLY where an Exclusion Mask covers the right edge of the zone -> NOT falsely flagged!
        let rightMask = NormalizedRect(x: 0.86, y: 0.75, width: 0.06, height: 0.16)
        let boxAbuttingMask = NormalizedTextBox(x: 0.20, y: 0.30, width: 0.79, height: 0.40)
        let maskedReport = EdgeClipDetector.detectClippedEdges(
            textBoxes: [boxAbuttingMask],
            activeZone: zone,
            exclusionMasks: [rightMask],
            margin: 0.025
        )
        #expect(!maskedReport.touchedEdges.contains(.right))
    }

    @Test("Expands only touched edges and clamps strictly inside video bounds 0...1")
    func directionalAutoExpandClamping() {
        let base = NormalizedRect(x: 0.10, y: 0.78, width: 0.80, height: 0.16)

        // Expand top only: bottom, left, right stay stationary
        let topExpanded = base.expandedForClippedEdges(
            [.top],
            verticalPadFraction: 0.15,
            horizontalPadFraction: 0.10,
            minimumStep: 0.0
        )
        #expect(abs(topExpanded.x - base.x) < 1e-9)
        #expect(abs(topExpanded.maxX - base.maxX) < 1e-9)
        #expect(abs(topExpanded.maxY - base.maxY) < 1e-9)
        #expect(topExpanded.y < base.y)
        #expect(abs(topExpanded.height - (base.height * 1.15)) < 1e-9)

        // Expand bottom & right near frame boundary -> clamps strictly to 1.0
        let nearCorner = NormalizedRect(x: 0.80, y: 0.85, width: 0.18, height: 0.13)
        let cornerExpanded = nearCorner.expandedForClippedEdges([.bottom, .right])
        #expect(cornerExpanded.x == nearCorner.x)
        #expect(cornerExpanded.y == nearCorner.y)
        #expect(cornerExpanded.maxX <= 1.0 + 1e-9)
        #expect(cornerExpanded.maxY <= 1.0 + 1e-9)
        #expect(cornerExpanded.maxX > nearCorner.maxX)
        #expect(cornerExpanded.maxY > nearCorner.maxY)
    }

    @Test("CueClusterer groups similar consecutive frames, bridges short blips, and splits transitions cleanly")
    func clustererGroupingAndSplitting() {
        let samples: [Stage1FrameSample] = [
            Stage1FrameSample(frameIndex: 0, timestampMs: 0, rawText: ""),
            Stage1FrameSample(frameIndex: 1, timestampMs: 250, rawText: "All relays are online.", confidence: 0.90, dHash: 0x0F0F_0F0F_0F0F_0F0F),
            Stage1FrameSample(frameIndex: 2, timestampMs: 500, rawText: "All relays are online!", confidence: 0.96, dHash: 0x0F0F_0F0F_0F0F_0F0F),
            // Single 250ms OCR dropout bridged because gap <= 500ms
            Stage1FrameSample(frameIndex: 3, timestampMs: 750, rawText: ""),
            Stage1FrameSample(frameIndex: 4, timestampMs: 1000, rawText: "All relays are online.", confidence: 0.94, dHash: 0x0F0F_0F0F_0F0F_0F0E, clippedEdges: [.top]),
            // Direct back-to-back dialogue switch with zero empty gap -> must split cleanly!
            Stage1FrameSample(frameIndex: 5, timestampMs: 1250, rawText: "Locking on to target alpha.", confidence: 0.95, dHash: 0xF0F0_F0F0_F0F0_F0F0),
            Stage1FrameSample(frameIndex: 6, timestampMs: 1500, rawText: "Locking on to target alpha.", confidence: 0.97, dHash: 0xF0F0_F0F0_F0F0_F0F0),
            Stage1FrameSample(frameIndex: 7, timestampMs: 1750, rawText: ""),
        ]

        let cues = CueClusterer.cluster(samples: samples, similarityThreshold: 0.85, maxMergeGapMs: 500, stepIntervalMs: 250)
        #expect(cues.count == 2)
        #expect(cues[0].representativeText.contains("relays"))
        #expect(cues[0].startMs == 250)
        #expect(cues[0].startBracketLowMs == 0)
        #expect(cues[0].endBracketHighMs == 1250)
        #expect(cues[0].clippedEdges == [.top])

        #expect(cues[1].representativeText == "Locking on to target alpha.")
        #expect(cues[1].startMs == 1250)
        #expect(cues[1].startBracketLowMs == 1000)
    }

    @Test("FFmpegStage1Pipeline places drawbox before crop and streams exact RGBA frames with mask blackout")
    func stage1PipelineDrawboxBeforeCropAndLiveRGBAStream() throws {
        let zone = NormalizedRect(x: 0.10, y: 0.60, width: 0.80, height: 0.30)
        let mask = NormalizedRect(x: 0.10, y: 0.60, width: 0.25, height: 0.30)

        let args = FFmpegStage1Pipeline.streamArguments(
            videoPath: "/tmp/sample.mkv",
            zone: zone,
            exclusionMasks: [mask],
            codedWidth: 640,
            codedHeight: 360,
            sampleAspectRatio: "1:1",
            sampleFPS: 4.0,
            useVideoToolbox: false
        )
        let vfIdx = try #require(args.firstIndex(of: "-vf"))
        let vf = args[vfIdx + 1]
        let drawboxPos = try #require(vf.range(of: "drawbox="))
        let cropPos = try #require(vf.range(of: "crop="))
        #expect(drawboxPos.lowerBound < cropPos.lowerBound)
        #expect(vf.contains("color=black@1:t=fill"))
        #expect(args.contains("-nostdin"))
        #expect(args.contains("rgba"))

        // Live execution against generated solid-white lavfi video to verify exact byte alignment + mask blackout!
        let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else { return }

        let dims = FFmpegStage1Pipeline.outputDimensions(for: zone, codedWidth: 320, codedHeight: 180)
        let bytesPerFrame = dims.width * dims.height * 4
        let vfLive = "fps=4.000,\(CropFilterBuilder.filterGraph(zone: zone, exclusionMasks: [mask], codedWidth: 320, codedHeight: 180))"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = [
            "-hide_banner", "-loglevel", "error", "-nostdin",
            "-f", "lavfi", "-i", "color=c=white:s=320x180:r=24:d=0.5",
            "-vf", vfLive,
            "-f", "rawvideo", "-pix_fmt", "rgba", "pipe:1",
        ]
        let outPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let rawData = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        #expect(proc.terminationStatus == 0)
        #expect(rawData.count >= bytesPerFrame * 2)
        #expect(rawData.count % bytesPerFrame == 0)

        // Left pixel (covered by Exclusion Mask) must be solid black (R=0, G=0, B=0)
        let maskedOffset = ((dims.height / 2) * dims.width + 4) * 4
        #expect(rawData[maskedOffset] < 10 && rawData[maskedOffset + 1] < 10 && rawData[maskedOffset + 2] < 10)
        // Right pixel (unmasked white) must stay bright white (> 235)
        let unmaskedOffset = ((dims.height / 2) * dims.width + (dims.width - 6)) * 4
        #expect(rawData[unmaskedOffset] > 235 && rawData[unmaskedOffset + 1] > 235 && rawData[unmaskedOffset + 2] > 235)

        let cg = FFmpegStage1Pipeline.makeCGImage(fromRGBA: rawData.prefix(bytesPerFrame), width: dims.width, height: dims.height)
        #expect(cg?.width == dims.width && cg?.height == dims.height)
    }
}
