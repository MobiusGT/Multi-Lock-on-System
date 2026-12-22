import AVFoundation
import CoreText
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// Short H.264 clips written with AVFoundation, so these tests need no installed tools.
enum VideoFixture {
    static let fps = 4.0

    static func image(_ lines: [(text: String, midY: Double)], size: CGSize = CGSize(width: 1280, height: 720)) -> CGImage {
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let colors = [CGColor(srgbRed: 0.1, green: 0.2, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.3, green: 0.4, blue: 0.5, alpha: 1)]
        let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
        for line in lines {
            let text = NSAttributedString(string: line.text, attributes: [
                .font: CTFontCreateWithName("Helvetica-Bold" as CFString, 44, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            ])
            let ctLine = CTLineCreateWithAttributedString(text)
            let bounds = CTLineGetBoundsWithOptions(ctLine, .useOpticalBounds)
            context.textPosition = CGPoint(x: (size.width - bounds.width) / 2, y: size.height * (1 - line.midY) - 16)
            CTLineDraw(ctLine, context)
        }
        return context.makeImage()!
    }

    /// Writes `seconds` of video at 4 fps. `lines` gives the subtitles on screen at each time.
    static func write(
        to url: URL, seconds: Int, lines: @Sendable (Double) -> [(text: String, midY: Double)]
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1280, AVVideoHeightKey: 720,
        ])
        let attributes = CVPixelBufferCreationAttributes(
            pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA), size: .init(width: 1280, height: 720)
        )
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 4) {
            let picture = image(lines(Double(frame) / 4))
            let buffer = try CVMutablePixelBuffer(attributes)
            buffer.withUnsafeBuffer { buffer in
                CVPixelBufferLockBaseAddress(buffer, [])
                let context = CGContext(
                    data: CVPixelBufferGetBaseAddress(buffer), width: 1280, height: 720, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                )
                context?.draw(picture, in: CGRect(x: 0, y: 0, width: 1280, height: 720))
                CVPixelBufferUnlockBaseAddress(buffer, [])
            }
            try await receiver.append(CVReadOnlyPixelBuffer(buffer), with: CMTime(value: Int64(frame), timescale: 4))
        }
        receiver.finish()
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }
}

@MainActor
struct ExternalToolFallbackTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "tools-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("A video opened before the startup tool check finishes shows its frame")
    func frameLoadsBeforeStartupProbe() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appending(path: "clip.mov")
        try await VideoFixture.write(to: video, seconds: 2) { _ in [("Hello there", 0.9)] }

        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: directory)
        let job = ExtractionJob(title: "Clip", sourcePath: video.path)
        job.durationSeconds = 2
        container.mainContext.insert(job)
        #expect(!model.dependencies.hasCompletedInitialProbe)
        model.ensureFrameLoaded(for: job)
        await model.frameScrubber.waitForIdle()
        #expect(model.frameScrubber.errorMessage == nil)
        #expect(model.frameScrubber.currentFrame != nil)
    }

    /// Search paths of an app opened from Finder, with Homebrew and home folders inside `root`.
    private func finderEnvironment(_ root: URL) -> DependencySearchEnvironment {
        DependencySearchEnvironment(
            homeDirectory: root.path, appManagedBinDirectory: root.appending(path: "managed").path,
            pathEntries: "/usr/bin:/bin:/usr/sbin:/sbin".split(separator: ":").map(String.init),
            homebrewBinDirectories: [root.appending(path: "homebrew/bin").path]
        )
    }

    @Test("An app opened from Finder knows where Homebrew's ffmpeg is before and after the startup check")
    func resolvesWithFinderPath() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appending(path: "homebrew/bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let ffmpeg = bin.appending(path: "ffmpeg")
        try Data("#!/bin/sh\necho 'ffmpeg version 9.1 Copyright'\n".utf8).write(to: ffmpeg)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path)

        let manager = DependencyManager(environment: finderEnvironment(root))
        #expect(!manager.hasCompletedInitialProbe)
        #expect(manager.probes[.ffmpeg]?.executablePath == ffmpeg.path)
        await manager.probeAll()
        #expect(manager.probes[.ffmpeg]?.executablePath == ffmpeg.path)
        #expect(manager.probes[.ffmpeg]?.version == "9.1")
    }

    @Test("Without a usable ffmpeg, the player and cue stills use the built-in decoder", arguments: [nil, "/usr/bin/false"])
    func decodesWithoutFFmpeg(ffmpeg: String?) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "clip.mov")
        try await VideoFixture.write(to: video, seconds: 2) { _ in [("Hello there", 0.9)] }

        let scrubber = FrameScrubberController()
        scrubber.requestFrame(
            jobUID: UUID(), jobTitle: "Clip", videoPath: video.path, timestamp: 1, duration: 2,
            displayAspectRatio: 16.0 / 9.0, ffmpegPath: ffmpeg
        )
        await scrubber.waitForIdle()
        #expect(scrubber.errorMessage == nil)
        #expect(scrubber.decodeSource == .builtIn)
        #expect(scrubber.currentFrame?.width == 1280)

        let still = await CueStillLoader().still(for: CueStillDescriptor(
            jobID: UUID(), cueID: UUID(), sourcePath: video.path, startMs: 500, endMs: 1_500, cropFilename: "",
            zone: .defaultBottomZone, revision: 0
        ), ffmpeg: ffmpeg)
        #expect(still?.width == 1280)

        // An unreadable file reports the file, never a missing tool.
        let broken = root.appending(path: "broken.mkv")
        try Data("not a video".utf8).write(to: broken)
        scrubber.requestFrame(
            jobUID: UUID(), jobTitle: "Broken", videoPath: broken.path, timestamp: 1, duration: 2,
            displayAspectRatio: 16.0 / 9.0, ffmpegPath: ffmpeg
        )
        await scrubber.waitForIdle()
        #expect(scrubber.errorMessage?.hasPrefix("Could not decode the frame") == true)
    }

    @Test("All scans read a real video and agree on the zones", arguments: CaptureZoneScanMode.allCases)
    func scansRealVideo(mode: CaptureZoneScanMode) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "clip.mov")
        try await VideoFixture.write(to: video, seconds: 30) { time in
            var lines = [(text: "The store room is empty", midY: 0.90)]
            if time.truncatingRemainder(dividingBy: 10) < 4 { lines.append(("Somebody is calling", 0.08)) }
            return lines
        }
        let times = mode.sampleTimes(duration: 30, frameRate: VideoFixture.fps)
        let result = try await CaptureZoneSampler.detect(
            times: times, exclusionMasks: [], frames: CaptureZoneSampler.frames(from: .file(video), mode: mode),
            onProgress: { _, _ in }
        )
        let bottom = try #require(result.bottomZone)
        let top = try #require(result.topZone)
        #expect(result.sampledFrameCount == times.count && result.bottomFrameCount == times.count)
        #expect(bottom.y < 0.87 && bottom.y > 0.7 && bottom.maxY > 0.92)
        #expect(top.y < 0.06 && top.maxY > 0.10 && top.maxY < 0.3)
    }

    @Test("A Deep Scan asks for every frame once, in order, and stops where the video ends before the audio")
    func deepScanReadsEveryFrame() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "clip.mov")
        try await VideoFixture.write(to: video, seconds: 10) { _ in [("The store room is empty", 0.90)] }
        let index = try await VideoPacketIndexer.index(.file(video))
        #expect(index.count == 40)
        func frames(_ duration: Double) -> [Int] {
            CaptureZoneSampler.requests(
                for: CaptureZoneScanMode.deep.sampleTimes(duration: duration, frameRate: VideoFixture.fps), in: index
            ).compactMap { if case .frameIndex(let number) = $0.target { number } else { nil } }
        }
        #expect(frames(10) == Array(0..<40))
        #expect(frames(13) == Array(0..<40))
    }

    @Test("Cancelling a scan in the model leaves the zones and Undo untouched")
    func cancelledScanKeepsZones() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "clip.mov")
        try await VideoFixture.write(to: video, seconds: 20) { _ in [("The store room is empty", 0.80)] }
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        let preset = ShowPreset(name: "Test")
        let job = ExtractionJob(title: "Clip", sourcePath: video.path)
        job.durationSeconds = 20
        job.frameRate = VideoFixture.fps
        container.mainContext.insert(preset)
        container.mainContext.insert(job)
        try container.mainContext.save()
        model.selectedPresetUID = preset.uid
        let original = (preset.bottomZone, preset.topZone, preset.hasTopZone)
        let undo = UndoManager()

        model.autoDetectCaptureZones(for: job.uid, mode: .deep, undoManager: undo)
        let task = try #require(model.captureZoneTask)
        #expect(model.captureZoneStatus?.phase == .running(finished: 0, total: 80))
        model.cancelCaptureZoneDetection()
        await task.value
        #expect(model.captureZoneStatus == nil && !undo.canUndo)
        #expect(preset.bottomZone == original.0 && preset.topZone == original.1 && preset.hasTopZone == original.2)

        // The same scan changes the zones when it runs to the end.
        model.autoDetectCaptureZones(for: job.uid, mode: .deep, undoManager: undo)
        await model.captureZoneTask?.value
        #expect(preset.bottomZone != original.0 && undo.canUndo)
    }

    @Test("Re-crops and probe images are named by cue, so renumbering or a later run never overwrites another image")
    func recropsFollowTheirCue() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let jobUID = UUID()
        let cache = StageCacheManager(rootDirectory: root)
        let crops = cache.stage1CropsDirectory(for: jobUID)
        try FileManager.default.createDirectory(at: crops, withIntermediateDirectories: true)
        let legacy = crops.appending(path: "cue_0001_recrop.png")
        try Data("legacy".utf8).write(to: legacy)
        let video = root.appending(path: "source.mkv")
        try Data("source".utf8).write(to: video)

        // Stands in for ffmpeg: every pixel of the crop has the shade of the current run.
        let tool = root.appending(path: "ffmpeg"), shade = root.appending(path: "shade")
        try Data("#!/bin/sh\nhead -c 4000000 /dev/zero | tr '\\0' \"$(cat '\(shade.path)')\"\nexit 0\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        func recrop(_ cue: CachedStage1Cue, shade value: String) throws -> (name: String, bytes: Data) {
            try Data(value.utf8).write(to: shade)
            let result = try #require(Stage1Runner.extractPaddedRecropPNG(
                videoPath: video.path, codedWidth: 640, codedHeight: 360, sampleAspectRatio: "1:1", durationSeconds: 60,
                ffmpegPath: tool.path, jobUID: jobUID, cueID: cue.id, startMs: cue.startMs, endMs: cue.endMs,
                currentRect: .defaultBottomZone, exclusionMasks: [], cacheRootDirectory: root
            ))
            let url = try #require(CropPathResolver.resolve(cropsDir: crops, filename: result.cropFilename))
            return (result.cropFilename, try Data(contentsOf: url))
        }

        var cues = (0..<3).map { CachedStage1Cue(index: $0 + 1, startMs: $0 * 5_000, endMs: $0 * 5_000 + 2_000, rawText: "Line") }
        var expected: [String: Data] = [:]
        for (cue, shade) in zip(cues, ["A", "B", "C"]) {
            let written = try recrop(cue, shade: shade)
            #expect(expected.updateValue(written.bytes, forKey: written.name) == nil)
        }
        #expect(Set(expected.values).count == 3)

        // Delete the first cue and insert one in the middle. Every number now belongs to another cue.
        cues.removeFirst()
        cues.insert(CachedStage1Cue(index: 0, startMs: 8_000, endMs: 9_500, rawText: "New"), at: 1)
        for index in cues.indices { cues[index].index = index + 1 }
        let inserted = try recrop(cues[1], shade: "D")
        #expect(expected.updateValue(inserted.bytes, forKey: inserted.name) == nil)

        // Two Stage 2 runs each probe their first gap.
        for value in ["E", "F"] {
            try Data(value.utf8).write(to: shade)
            let probe = try #require(Stage1Runner.extractMissingLineProbePNG(
                videoPath: video.path, codedWidth: 640, codedHeight: 360, sampleAspectRatio: "1:1", durationSeconds: 60,
                ffmpegPath: tool.path, jobUID: jobUID, cueID: UUID(), midpointMs: 9_000, exclusionMasks: [],
                cacheRootDirectory: root
            ))
            #expect(expected.updateValue(try Data(contentsOf: URL(filePath: probe.cropPath)), forKey: probe.cropFilename) == nil)
        }
        #expect(Set(expected.values).count == 6)
        for (name, bytes) in expected {
            let url = try #require(CropPathResolver.resolve(cropsDir: crops, filename: name))
            #expect(try Data(contentsOf: url) == bytes)
        }

        // Projects from before 16e keep their index-named file.
        #expect(CropPathResolver.resolve(cropsDir: crops, filename: "cue_0001_recrop.png") != nil)
        #expect(try Data(contentsOf: legacy) == Data("legacy".utf8))
    }
}
