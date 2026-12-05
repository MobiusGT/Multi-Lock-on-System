import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("CropGeometry & CropFilterBuilder")
struct CropGeometryTests {
    @Test("Clamps normalized coordinates strictly inside 0...1 and preserves size when moved")
    func normalizedClampingAndMovement() {
        let outOfBounds = NormalizedRect(x: -0.25, y: 0.95, width: 1.4, height: 0.01).clamped()
        #expect(outOfBounds.x >= 0.0)
        #expect(outOfBounds.y >= 0.0)
        #expect(outOfBounds.width == 1.0)
        #expect(outOfBounds.height == NormalizedRect.minimumDimension)
        #expect(outOfBounds.maxX <= 1.0 + 1e-9)
        #expect(outOfBounds.maxY <= 1.0 + 1e-9)

        let base = NormalizedRect(x: 0.10, y: 0.75, width: 0.80, height: 0.15)
        let pushedRight = base.moved(dx: 0.50, dy: 0.50)
        #expect(abs(pushedRight.width - 0.80) < 1e-9)
        #expect(abs(pushedRight.height - 0.15) < 1e-9)
        #expect(abs(pushedRight.x - 0.20) < 1e-9)
        #expect(abs(pushedRight.y - 0.85) < 1e-9)

        // Corner resize keeps opposite corner anchored and respects minimum dimension.
        let resized = base.resized(corner: .topLeft, dx: 0.05, dy: -0.05)
        #expect(abs(resized.maxX - base.maxX) < 1e-9)
        #expect(abs(resized.maxY - base.maxY) < 1e-9)
        #expect(abs(resized.x - 0.15) < 1e-9)
        #expect(abs(resized.y - 0.70) < 1e-9)

        let collapsed = base.resized(corner: .bottomRight, dx: -10.0, dy: -10.0)
        #expect(collapsed.width >= NormalizedRect.minimumDimension - 1e-9)
        #expect(collapsed.height >= NormalizedRect.minimumDimension - 1e-9)
    }

    @Test("Produces even-pixel ffmpeg crop and drawbox coordinates across 16:9, 4:3, and edge clamping")
    func evenPixelConversion16x9And4x3() {
        // 16:9 1920x1080
        let zone16 = NormalizedRect.defaultBottomZone
        let px16 = CropFilterBuilder.codedPixelRect(for: zone16, codedWidth: 1920, codedHeight: 1080)
        #expect(px16.x % 2 == 0 && px16.y % 2 == 0)
        #expect(px16.width % 2 == 0 && px16.height % 2 == 0)
        #expect(px16.x + px16.width <= 1920)
        #expect(px16.y + px16.height <= 1080)
        #expect(px16.x == 152 && px16.y == 842)

        // 4:3 1440x1080 with near-edge bottom-right corner
        let edgeMask = NormalizedRect(x: 0.91, y: 0.92, width: 0.09, height: 0.08)
        let px43 = CropFilterBuilder.codedPixelRect(for: edgeMask, codedWidth: 1440, codedHeight: 1080)
        #expect(px43.x % 2 == 0 && px43.y % 2 == 0)
        #expect(px43.width % 2 == 0 && px43.height % 2 == 0)
        #expect(px43.x + px43.width <= 1440)
        #expect(px43.y + px43.height <= 1080)
        #expect(px43.width >= 2 && px43.height >= 2)
    }

    @Test("Handles anamorphic DVD SAR 32:27 DAR 16:9 cleanly and places drawbox before crop")
    func anamorphicDVDFilterGraph() throws {
        let zone = NormalizedRect(x: 0.10, y: 0.80, width: 0.80, height: 0.15)
        let mask = NormalizedRect(x: 0.82, y: 0.04, width: 0.14, height: 0.08)

        let coded = CropFilterBuilder.codedPixelRect(for: zone, codedWidth: 720, codedHeight: 480)
        let display = CropFilterBuilder.displayPixelRect(
            for: zone,
            codedWidth: 720,
            codedHeight: 480,
            sampleAspectRatio: "32:27"
        )
        #expect(coded.width % 2 == 0 && coded.height % 2 == 0)
        #expect(display.width > coded.width) // Stretched to 16:9 display width (~854)
        #expect(display.height == coded.height)

        let graph = CropFilterBuilder.filterGraph(
            zone: zone,
            exclusionMasks: [mask],
            codedWidth: 720,
            codedHeight: 480,
            sampleAspectRatio: "32:27"
        )
        let drawboxRange = try #require(graph.range(of: "drawbox="))
        let cropRange = try #require(graph.range(of: "crop="))
        let scaleRange = try #require(graph.range(of: "scale=trunc(iw*sar/2)*2:ih,setsar=1"))
        #expect(drawboxRange.lowerBound < cropRange.lowerBound)
        #expect(cropRange.lowerBound < scaleRange.lowerBound)
        #expect(graph.contains("color=black@1:t=fill"))
    }

    @Test("Generated drawbox + crop filter graph executes cleanly with ffmpeg")
    func liveFFmpegDrawboxAndCropExecution() throws {
        let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else { return }

        let graph = CropFilterBuilder.filterGraph(
            zone: .defaultBottomZone,
            exclusionMasks: [.defaultExclusionMask],
            codedWidth: 640,
            codedHeight: 360,
            sampleAspectRatio: "1:1"
        )
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-nostdin", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=0.2",
            "-frames:v", "1",
            "-vf", "\(graph),format=yuvj420p",
            "-f", "image2pipe", "-vcodec", "mjpeg", "pipe:1",
        ]
        let outPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let jpegData = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        #expect(process.terminationStatus == 0)
        #expect(jpegData.prefix(2) == Data([0xFF, 0xD8]))
    }
}
