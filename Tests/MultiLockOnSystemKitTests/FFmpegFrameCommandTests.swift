import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("FFmpegFrameCommand")
struct FFmpegFrameCommandTests {
    @Test("Places fast seek -ss before -i and includes VideoToolbox hwaccel")
    func videoToolboxArgumentOrdering() throws {
        let args = FFmpegFrameCommand.arguments(
            forVideoPath: "/tmp/sample.mkv",
            atSeconds: 42.375,
            decodeMode: .videoToolbox,
            maxDimension: 1280,
            jpegQuality: 3
        )

        #expect(args.contains("-nostdin"))
        let hwIndex = try #require(args.firstIndex(of: "-hwaccel"))
        #expect(args[hwIndex + 1] == "videotoolbox")

        let ssIndex = try #require(args.firstIndex(of: "-ss"))
        let inputIndex = try #require(args.firstIndex(of: "-i"))
        #expect(ssIndex < inputIndex)
        #expect(args[ssIndex + 1] == "42.375")
        #expect(args[inputIndex + 1] == "/tmp/sample.mkv")

        #expect(args.contains("-frames:v"))
        #expect(args.contains("image2pipe"))
        #expect(args.contains("mjpeg"))
        #expect(args.last == "pipe:1")
    }

    @Test("Software fallback omits -hwaccel while preserving fast seek before -i")
    func softwareFallbackOmitsHwaccel() throws {
        let args = FFmpegFrameCommand.arguments(
            forVideoPath: "/tmp/hevc10bit.mkv",
            atSeconds: 1.5,
            decodeMode: .software,
            maxDimension: nil,
            jpegQuality: 2
        )

        #expect(!args.contains("-hwaccel"))
        #expect(!args.contains("videotoolbox"))

        let ssIndex = try #require(args.firstIndex(of: "-ss"))
        let inputIndex = try #require(args.firstIndex(of: "-i"))
        #expect(ssIndex < inputIndex)

        let vfIndex = try #require(args.firstIndex(of: "-vf"))
        #expect(args[vfIndex + 1] == "format=yuvj420p")
    }

    @Test("Computes exact frame stepping and timecode rollover from probed FPS")
    func frameMathAndTimecodeFormatting() {
        let fps = 24000.0 / 1001.0 // 23.976023976...
        #expect(abs(FFmpegFrameCommand.frameDuration(fps: fps) - (1001.0 / 24000.0)) < 1e-9)

        let t0 = 0.0
        let t1 = FFmpegFrameCommand.stepFrame(from: t0, deltaFrames: 1, fps: fps, duration: 120.0)
        #expect(FFmpegFrameCommand.frameIndex(atSeconds: t1, fps: fps) == 1)
        let t2 = FFmpegFrameCommand.stepFrame(from: t1, deltaFrames: 23, fps: fps, duration: 120.0)
        #expect(FFmpegFrameCommand.frameIndex(atSeconds: t2, fps: fps) == 24)
        #expect(abs(t2 - 1.001) < 1e-6)

        // Stepping back returns cleanly to frame 0 without negative drift.
        let back = FFmpegFrameCommand.stepFrame(from: t1, deltaFrames: -5, fps: fps, duration: 120.0)
        #expect(back == 0.0)

        // Seconds jump clamps to duration.
        let jumped = FFmpegFrameCommand.stepSeconds(from: 119.5, deltaSeconds: 1.0, duration: 120.0)
        #expect(jumped == 120.0)

        // Timecode formatting handles millisecond rollover cleanly.
        #expect(FFmpegFrameCommand.formatTimecode(0) == "00:00:00.000")
        #expect(FFmpegFrameCommand.formatTimecode(59.9996) == "00:01:00.000")
        #expect(FFmpegFrameCommand.formatTimecode(3723.456) == "01:02:03.456")
        #expect(FFmpegFrameCommand.formatTimecode(-2.5) == "00:00:00.000")
    }

    @Test("Extracts a real JPEG frame from a generated lavfi MKV via ffmpeg")
    func liveFrameExtractionDecodesValidJPEG() throws {
        let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else {
            return
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mlos-frame-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let videoURL = tmpDir.appendingPathComponent("scrub_test.mkv")
        let makeProc = Process()
        makeProc.executableURL = URL(fileURLWithPath: ffmpegPath)
        makeProc.arguments = [
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=2",
            "-c:v", "libx264", "-pix_fmt", "yuv420p",
            videoURL.path,
        ]
        makeProc.standardInput = FileHandle.nullDevice
        makeProc.standardOutput = FileHandle.nullDevice
        makeProc.standardError = FileHandle.nullDevice
        try makeProc.run()
        makeProc.waitUntilExit()
        #expect(makeProc.terminationStatus == 0)

        func runExtract(mode: FrameDecodeMode) throws -> (Int32, Data) {
            let extractProc = Process()
            extractProc.executableURL = URL(fileURLWithPath: ffmpegPath)
            extractProc.arguments = FFmpegFrameCommand.arguments(
                forVideoPath: videoURL.path,
                atSeconds: 1.0,
                decodeMode: mode,
                maxDimension: 640
            )
            let outPipe = Pipe()
            extractProc.standardInput = FileHandle.nullDevice
            extractProc.standardOutput = outPipe
            extractProc.standardError = FileHandle.nullDevice
            try extractProc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            extractProc.waitUntilExit()
            return (extractProc.terminationStatus, data)
        }

        // Try VideoToolbox first, falling back to software if sandbox blocks VideoToolbox XPC.
        var (status, jpegData) = try runExtract(mode: .videoToolbox)
        if status != 0 || jpegData.isEmpty {
            (status, jpegData) = try runExtract(mode: .software)
        }
        #expect(status == 0)
        #expect(jpegData.count > 1024)
        // JPEG SOI marker: 0xFF 0xD8
        #expect(jpegData.prefix(2) == Data([0xFF, 0xD8]))
    }
}
