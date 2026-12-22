import CoreGraphics
import CoreText
import Foundation
import MultiLockOnSystemKit
import Testing
@testable import MultiLockOnSystem

/// SD clips with outlined subtitles burned in at known frames over a background that never stops moving.
enum HardsubFixture {
    struct Line: Sendable {
        let text: String
        let frames: Range<Int>
        var fade = 0
        var midX = 0.5
        var midY = 0.88
        init(_ text: String, _ frames: Range<Int>, fade: Int = 0, midX: Double = 0.5, midY: Double = 0.88) {
            (self.text, self.frames, self.fade, self.midX, self.midY) = (text, frames, fade, midX, midY)
        }
    }

    static let size = CGSize(width: 640, height: 480)
    static let fps = 24_000.0 / 1_001.0
    static let ffmpeg = DependencyResolver.resolve(tool: .ffmpeg).executablePath
    static let ffprobe = DependencyResolver.resolve(tool: .ffprobe).executablePath

    /// Long-GOP MPEG-4 with B-frames in AVI, like the DivX and Xvid releases that drifted.
    static let xvidAVI = ["-c:v", "mpeg4", "-q:v", "4", "-g", "300", "-bf", "2", "-pix_fmt", "yuv420p"]
    static let h264MKV = ["-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-g", "250", "-pix_fmt", "yuv420p"]

    private struct Random {
        var state: UInt64
        mutating func next(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Double(state >> 33) / Double(1 << 31) * (range.upperBound - range.lowerBound)
        }
    }

    /// A wide painted scene with hard edges, so the pan crosses the subtitle zone with real contrast.
    private static func scene(_ seed: UInt64) -> CGImage {
        let width = 1_280, height = Int(size.height)
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        var random = Random(state: seed)
        context.setFillColor(CGColor(srgbRed: 0.35, green: 0.45, blue: 0.55, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for _ in 0..<150 {
            context.setFillColor(CGColor(
                srgbRed: random.next(0.05...0.95), green: random.next(0.05...0.95), blue: random.next(0.05...0.95), alpha: 1
            ))
            let rect = CGRect(
                x: random.next(-80...1_280), y: random.next(-40...480),
                width: random.next(20...160), height: random.next(10...110)
            )
            random.next(0...1) < 0.5 ? context.fillEllipse(in: rect) : context.fill(rect)
        }
        context.setStrokeColor(CGColor(gray: 0.05, alpha: 1))
        for _ in 0..<60 {
            context.setLineWidth(random.next(1...3))
            context.move(to: CGPoint(x: random.next(0...1_280), y: random.next(0...480)))
            context.addLine(to: CGPoint(x: random.next(0...1_280), y: random.next(0...480)))
            context.strokePath()
        }
        return context.makeImage()!
    }

    static func draw(_ text: String, midX: Double = 0.5, midY: Double, alpha: Double, in context: CGContext, fontSize: Double = 27) {
        let font = CTFontCreateWithName("Arial-BoldMT" as CFString, fontSize, nil)
        let rows = text.components(separatedBy: "\n")
        for (row, string) in rows.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]))
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            // The last row stays in place and earlier rows stack above it, like dialogue at the bottom of the screen.
            let baseline = size.height * (1 - midY) - fontSize * 0.35 + Double(rows.count - 1 - row) * fontSize * 1.2
            context.saveGState()
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setLineJoin(.round)
            for (mode, gray) in [(CGTextDrawingMode.stroke, 0.0), (.fill, 1.0)] {
                context.setTextDrawingMode(mode)
                context.setLineWidth(5)
                context.setStrokeColor(CGColor(gray: gray, alpha: 1))
                context.setFillColor(CGColor(gray: gray, alpha: 1))
                context.textPosition = CGPoint(x: size.width * midX - bounds.width / 2, y: baseline)
                CTLineDraw(line, context)
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    /// Writes the clip and returns the container time of every frame in milliseconds. With `keeping`, the file leaves
    /// the other frames out, which gives it a variable frame rate. They get the time of the next frame that is kept.
    static func write(
        to url: URL, frames: Int, lines: [Line], sceneCuts: [Int] = [], pan: Double = 6, codec: [String], keeping: [Int]? = nil,
        paint: (@Sendable (Int, CGContext) -> Void)? = nil
    ) throws -> [Int] {
        let ffmpeg = try #require(ffmpeg), ffprobe = try #require(ffprobe)
        let scenes = (0...sceneCuts.count).map { scene(UInt64(11 + $0 * 7)) }
        let process = Process(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = [
            "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "\(Int(size.width))x\(Int(size.height))",
            "-r", "24000/1001", "-i", "pipe:0",
        ] + (keeping.map { ["-vf", "select='\(FFmpegStage1Pipeline.anyOf($0.map { "eq(n,\($0))" }))'", "-fps_mode", "passthrough"] } ?? [])
            + codec + [url.path]
        process.standardInput = input
        try process.run()
        let bytesPerRow = Int(size.width) * 4
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        for frame in 0..<frames {
            let sceneIndex = sceneCuts.count { $0 <= frame }
            let offset = (Double(frame) * pan).truncatingRemainder(dividingBy: 640)
            context.draw(scenes[sceneIndex], in: CGRect(x: -offset, y: 0, width: 1_280, height: size.height))
            for line in lines where line.frames.contains(frame) {
                let edge = min(frame - line.frames.lowerBound, line.frames.upperBound - frame)
                let alpha = line.fade > 0 ? min(1, Double(edge) / Double(line.fade)) : 1
                draw(line.text, midX: line.midX, midY: line.midY, alpha: alpha, in: context)
            }
            paint?(frame, context)
            input.fileHandleForWriting.write(Data(bytes: context.data!, count: bytesPerRow * Int(size.height)))
        }
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)

        let probe = Process(), output = Pipe()
        probe.executableURL = URL(fileURLWithPath: ffprobe)
        probe.arguments = [
            "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=best_effort_timestamp_time",
            "-of", "csv=p=0", url.path,
        ]
        probe.standardOutput = output
        try probe.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        probe.waitUntilExit()
        // The last frame of an AVI with B-frames has no time of its own.
        let times = text.split(whereSeparator: \.isNewline).reduce(into: [Int]()) { times, field in
            let seconds = Double(field.split(separator: ",").first ?? "") ?? Double(times.last ?? 0) / 1_000 + 1 / fps
            times.append(Int((seconds * 1_000).rounded()))
        }
        let kept = keeping ?? Array(0..<frames)
        try #require(times.count == kept.count)
        return (0..<frames).map { frame in times[min(kept.count - 1, kept.firstIndex { $0 >= frame } ?? kept.count - 1)] }
    }

    static func runStage1(
        _ url: URL, frames: Int, root: URL, topZone: Bool = false, language: String = "eng", findsSigns: Bool = false
    ) async throws -> [CachedStage1Cue] {
        var engines = EngineConfiguration()
        engines.stage1TypesetSweepEnabled = findsSigns
        let request = Stage1RunRequest(
            jobUID: UUID(), videoPath: url.path, codedWidth: Int(size.width), codedHeight: Int(size.height),
            sampleAspectRatio: "1:1", frameRate: fps, durationSeconds: Double(frames) / fps,
            preset: ShowPresetSnapshot(
                sourceLanguage: language, bottomZone: .defaultBottomZone, hasTopZone: topZone, topZone: .defaultTopZone,
                exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: []
            ),
            engines: engines, ffmpegPath: try #require(ffmpeg), cacheRootDirectory: root, stage1Fingerprint: "test"
        )
        return try await Stage1Runner.run(request: request, processBox: ActiveProcessBox()) { _ in }.cues
    }
}

// One clip at a time. ffmpeg and Vision fill every core, and other suites check wall-clock deadlines meanwhile.
@Suite(
    "Stage 1 timing on burned-in subtitles", .serialized,
    .enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil)
)
struct Stage1TimingAccuracyTests {
    /// Extracts the clip and checks that every line came back once, at its own frames.
    private func check(
        _ lines: [HardsubFixture.Line], frames: Int, sceneCuts: [Int] = [], pan: Double = 6, container: String = "avi",
        topZone: Bool = false, toleranceMs: Int = 50, keeping: [Int]? = nil, paint: (@Sendable (Int, CGContext) -> Void)? = nil
    ) async throws -> [CachedStage1Cue] {
        let root = FileManager.default.temporaryDirectory.appending(path: "timing-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "clip.\(container)")
        // Decoding blocks its thread, so it runs where the app runs it.
        let (times, cues) = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            let times = try HardsubFixture.write(
                to: url, frames: frames, lines: lines, sceneCuts: sceneCuts, pan: pan,
                codec: container == "avi" ? HardsubFixture.xvidAVI : HardsubFixture.h264MKV, keeping: keeping, paint: paint
            )
            return (times, try await HardsubFixture.runStage1(url, frames: frames, root: root, topZone: topZone))
        }.value
        #expect(cues.count == lines.count, "\(cues.map { "\($0.startMs)-\($0.endMs) \($0.rawText)" })")
        for (cue, line) in zip(cues, lines) {
            #expect(CueClusterer.textSimilarity(cue.rawText, line.text) > 0.9, "\(cue.rawText)")
            let start = times[line.frames.lowerBound], end = times[line.frames.upperBound]
            #expect(abs(cue.startMs - start) <= toleranceMs, "\(line.text) starts at \(cue.startMs) instead of \(start)")
            #expect(abs(cue.endMs - end) <= toleranceMs, "\(line.text) ends at \(cue.endMs) instead of \(end)")
        }
        return cues
    }

    @Test("Lines over a panning, cutting background are exact and never split", arguments: ["avi", "mkv"])
    func movingBackground(container: String) async throws {
        _ = try await check([
            .init("We have to hurry before sunrise", 27..<101), .init("Where is everybody", 111..<123),
            .init("Look over there", 123..<135), .init("Run to the gate", 135..<147), .init("Do not stop now", 147..<158),
            .init("The store room is empty\nand nobody told us", 176..<262), .init("Hey.", 275..<291),
        ], frames: 310, sceneCuts: [62, 215], container: container)
    }

    @Test("NTSC film rate gives the container's own frame times, to the millisecond", arguments: ["avi", "mkv"])
    func ntscFrameTimes(container: String) async throws {
        _ = try await check([
            .init("Everything is ready for tonight", 31..<86), .init("Look over there", 101..<119),
            .init("They changed the lock again", 240..<283),
        ], frames: 300, container: container, toleranceMs: 1)
    }

    @Test("A variable frame rate gives the container's own frame times, to the millisecond")
    func variableFrameTimes() async throws {
        // A still picture lets the file drop frames, so one frame stays on screen for up to a second.
        let keeping = (0..<300).filter { ($0 % 5 != 2 && !(50..<74).contains($0) && !(130..<150).contains($0)) || [31, 86, 101, 160].contains($0) }
        _ = try await check([
            .init("Everything is ready for tonight", 31..<86), .init("They changed the lock again", 101..<160),
        ], frames: 300, pan: 0, container: "mkv", toleranceMs: 1, keeping: keeping)
    }

    @Test("Lines that start and end on hard scene changes stay on them", arguments: ["avi", "mkv"])
    func sceneChanges(container: String) async throws {
        _ = try await check([
            .init("They changed the lock again", 40..<96), .init("Where is everybody", 96..<130),
        ], frames: 170, sceneCuts: [40, 96, 130], container: container, toleranceMs: 1)
    }

    @Test("Three-frame fades keep their first and last visible frame", arguments: [0.0, 4.0])
    func shortFades(pan: Double) async throws {
        // The fixture draws the first frame of a fade fully transparent, so the first visible one follows it.
        _ = try await check([
            .init("The night is almost over", 20..<80, fade: 4), .init("Wait for me", 95..<140, fade: 4),
        ], frames: 170, pan: pan, container: "mkv", toleranceMs: 42)
    }

    @Test("Fades belong to the line")
    func fades() async throws {
        _ = try await check([
            .init("The night is almost over", 20..<80, fade: 5), .init("Wait for me", 80..<120, fade: 4),
        ], frames: 150, toleranceMs: 100)
    }

    @Test("Top and bottom lines keep their own times")
    func bothZones() async throws {
        let cues = try await check([
            .init("Follow the river to the bridge", 15..<90), .init("Kono te de tsukamu", 32..<120, midY: 0.09),
            .init("Then turn left at the old mill", 90..<140),
        ], frames: 165, pan: 0, topZone: true)
        #expect(cues.map(\.zone) == [.bottom, .top, .bottom])
    }

    @Test("Grain and line art on an empty screen give no cues")
    func emptyScreen() async throws {
        _ = try await check([], frames: 150, sceneCuts: [50, 100], pan: 4) { frame, context in
            var state = UInt64(frame / 6 + 3)
            func random(_ limit: Double) -> Double {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(state >> 33) / Double(1 << 31) * limit
            }
            // Strokes, dots and rings the size of letters inside the Bottom Zone.
            for _ in 0..<14 {
                context.setStrokeColor(CGColor(gray: random(1) < 0.5 ? 0.05 : 0.97, alpha: 1))
                context.setLineWidth(1 + random(3))
                let x = 60 + random(500), y = 25 + random(70), size = 4 + random(22)
                if random(1) < 0.4 {
                    context.strokeEllipse(in: CGRect(x: x, y: y, width: size, height: size))
                } else {
                    context.move(to: CGPoint(x: x, y: y))
                    context.addLine(to: CGPoint(x: x + (random(1) < 0.5 ? 0 : size), y: y + size))
                    context.strokePath()
                }
            }
        }
    }
}
