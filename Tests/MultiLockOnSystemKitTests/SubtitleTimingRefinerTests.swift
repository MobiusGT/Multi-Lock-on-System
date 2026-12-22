import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// Draws outlined subtitles over a background that pans and cuts, as brightness frames of one Crop Zone.
private struct LumaClip {
    struct Line {
        let text: String
        let frames: Range<Int>
        var fade = 0
        /// What OCR reads, by sample number within the line. Defaults to `text`.
        var readings: [String] = []
        init(_ text: String, _ frames: Range<Int>, fade: Int = 0, readings: [String] = []) {
            (self.text, self.frames, self.fade, self.readings) = (text, frames, fade, readings)
        }
    }

    static let width = 640, height = 112, fps = 24_000.0 / 1_001.0
    let lines: [Line]
    let count: Int
    var pan = 6
    var sceneCuts: [Int] = []
    /// How clearly the subtitle shows in single frames, such as the blurry first frames of a shot.
    var clarity: [Int: Double] = [:]
    /// Frames that the file leaves out. The one before them stays on screen, as in a variable frame rate.
    var dropped: Set<Int> = []

    static func ms(_ frame: Int) -> Int { Int((Double(frame) * 1_000 / fps).rounded()) }

    private static func context(width: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
    }

    private static func scene(_ seed: UInt64) -> [UInt8] {
        let context = context(width: 1_280)
        var state = seed
        func random(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Double(state >> 33) / Double(1 << 31) * (range.upperBound - range.lowerBound)
        }
        context.setFillColor(gray: 0.45, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1_280, height: height))
        for _ in 0..<110 {
            context.setFillColor(gray: random(0.02...0.98), alpha: 1)
            context.fill(CGRect(x: random(-60...1_280), y: random(-20...112), width: random(10...120), height: random(4...50)))
        }
        return pixels(context)
    }

    private static func pixels(_ context: CGContext) -> [UInt8] {
        Array(UnsafeRawBufferPointer(start: context.data!, count: context.width * context.height))
    }

    /// The pixels of the outlined text with their brightness and coverage, and one box per row.
    private static func drawing(_ text: String) -> (pixels: [(index: Int, fill: Double, cover: Double)], boxes: [NormalizedTextBox]) {
        let rows = text.components(separatedBy: "\n")
        var boxes: [NormalizedTextBox] = []
        func draw(fill: Double) -> [UInt8] {
            let context = context(width: width)
            for (row, string) in rows.enumerated() {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Arial-BoldMT" as CFString, 27, nil),
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ]))
                let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
                let x = (Double(width) - bounds.width) / 2, baseline = 24.0 + Double(rows.count - 1 - row) * 34
                if fill > 0 {
                    boxes.append(NormalizedTextBox(
                        x: x / Double(width), y: 1 - (baseline + 21) / Double(height),
                        width: bounds.width / Double(width), height: 24 / Double(height)
                    ))
                }
                context.setLineJoin(.round)
                context.setLineWidth(5)
                for (mode, gray) in [(CGTextDrawingMode.stroke, 1 - fill), (.fill, 1)] {
                    context.setTextDrawingMode(mode)
                    context.setStrokeColor(gray: gray, alpha: 1)
                    context.setFillColor(gray: gray, alpha: 1)
                    context.textPosition = CGPoint(x: x, y: baseline)
                    CTLineDraw(line, context)
                }
            }
            return pixels(context)
        }
        let cover = draw(fill: 0), fill = draw(fill: 1)
        let covered = cover.enumerated().filter { $0.element > 0 }
        return (covered.map { ($0.offset, Double(fill[$0.offset]), Double($0.element) / 255) }, boxes)
    }

    /// Runs the refiner on the clip, with one OCR sample every 250 ms.
    func refined(boxes includesBoxes: Bool = true, reader: @escaping SubtitleTimingRefiner.Reader = { _, _ in false }) -> [ClusteredCue] {
        let scenes = (0...sceneCuts.count).map { Self.scene(UInt64(5 + $0 * 13)) }
        let drawings = lines.map { Self.drawing($0.text) }
        let samples = (0..<Int(Double(count) / Self.fps * 4)).map { sample -> Stage1FrameSample in
            let time = sample * 250, frame = Int(Double(time) / 1_000 * Self.fps + 0.001)
            guard let index = lines.firstIndex(where: { $0.frames.contains(frame) }) else {
                return Stage1FrameSample(frameIndex: sample, timestampMs: time, rawText: "")
            }
            let line = lines[index]
            let first = Int((Double(line.frames.lowerBound) / Self.fps * 4).rounded(.up))
            let readings = line.readings
            return Stage1FrameSample(
                frameIndex: sample, timestampMs: time,
                rawText: readings.isEmpty ? line.text : readings[min(sample - first, readings.count - 1)],
                textBoxes: includesBoxes ? drawings[index].boxes : []
            )
        }
        let cues = CueClusterer.cluster(samples: samples, splitsOnAnyChange: true)
        var refiner = SubtitleTimingRefiner(cues: cues, fps: Self.fps, reader: reader)
        for frame in 0..<count where !refiner.isComplete && !dropped.contains(frame) {
            let scene = scenes[sceneCuts.count { $0 <= frame }]
            let offset = frame * pan % 640
            var luma: [UInt8] = []
            luma.reserveCapacity(Self.width * Self.height)
            for y in 0..<Self.height { luma += scene[y * 1_280 + offset..<y * 1_280 + offset + Self.width] }
            for (index, line) in lines.enumerated() where line.frames.contains(frame) {
                let edge = min(frame - line.frames.lowerBound + 1, line.frames.upperBound - frame)
                let alpha = (line.fade > 0 ? min(1, Double(edge) / Double(line.fade + 1)) : 1) * (clarity[frame] ?? 1)
                for pixel in drawings[index].pixels {
                    let cover = pixel.cover * alpha
                    luma[pixel.index] = UInt8(Double(luma[pixel.index]) * (1 - cover) + pixel.fill * cover)
                }
            }
            let next = (frame + 1..<count).first { !dropped.contains($0) }
            refiner.consume(SubtitleLumaFrame(
                timestampMs: Self.ms(frame), endMs: next.map(Self.ms), startsShot: sceneCuts.contains(frame),
                width: Self.width, height: Self.height, luma: luma
            ))
        }
        return refiner.finish()
    }

    /// Checks that every line came back once, at its own frames.
    func check(_ cues: [ClusteredCue], tolerance: Int = 1, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(cues.map(\.representativeText) == lines.map(\.text), sourceLocation: sourceLocation)
        for (cue, line) in zip(cues, lines) {
            let slack = Int((Double(tolerance) * 1_000 / Self.fps).rounded(.up))
            #expect(abs(cue.startMs - Self.ms(line.frames.lowerBound)) <= slack, "\(line.text) starts at \(cue.startMs)", sourceLocation: sourceLocation)
            #expect(abs(cue.endMs - Self.ms(line.frames.upperBound)) <= slack, "\(line.text) ends at \(cue.endMs)", sourceLocation: sourceLocation)
        }
        for (cue, next) in zip(cues, cues.dropFirst()) { #expect(cue.endMs <= next.startMs, sourceLocation: sourceLocation) }
    }
}

@Suite("Stroke-based subtitle timing")
struct SubtitleTimingRefinerTests {
    @Test("A still line over a panning, cutting background is one cue with exact times, whatever OCR reads")
    func movingBackground() {
        let clip = LumaClip(
            lines: [
                .init("We have to hurry before sunrise", 27..<131, readings: [
                    "We have to hurry before sunrise", "We have to hurry before sunrise", "We havo to hurny befora sunrisc",
                    "We have to hurry before sunrise", "T:he hav.e", "We have to hurry before sunrise",
                ]),
                .init("The store room is empty\nand nobody told us", 140..<200),
            ], count: 230, sceneCuts: [62, 95, 170]
        )
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("Rapid cuts between lines are exact and leave no gaps")
    func rapidCuts() {
        let clip = LumaClip(lines: [
            .init("Where is everybody", 11..<23), .init("Look over there", 23..<35), .init("Run to the gate", 35..<46),
            .init("Do not stop now", 46..<58), .init("Hey.", 58..<66), .init("Unit 01", 70..<82), .init("Unit 02", 82..<95),
            .init("Is he here?", 95..<107), .init("Is she here?", 107..<120),
        ], count: 140)
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("A still background does not hold a line on screen", arguments: [0, 2])
    func stillBackground(pan: Int) {
        let clip = LumaClip(lines: [
            .init("Follow the river to the bridge", 20..<75), .init("Then turn left", 75..<100), .init("Oh.", 120..<150),
        ], count: 200, pan: pan)
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("Times include the fades")
    func fades() {
        let clip = LumaClip(lines: [
            .init("The night is almost over", 20..<80, fade: 6), .init("Wait for me", 80..<120, fade: 5),
        ], count: 150)
        clip.check(clip.refined(), tolerance: 2)
    }

    @Test("Short fades are followed to their first and last visible frame", arguments: [0, 2, 6], [2, 3, 4])
    func shortFades(pan: Int, fade: Int) {
        let clip = LumaClip(lines: [
            .init("The night is almost over", 21..<80, fade: fade), .init("Wait for me", 95..<140, fade: fade),
        ], count: 170, pan: pan)
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("A line on a shot cut starts and ends on the cut although the frames around it are blurry", arguments: [1, 2])
    func blurryShotCuts(blurry: Int) {
        // The line shows through two whole shots. Its first frames are smeared, and so is what follows it.
        var clip = LumaClip(lines: [.init("They changed the lock again", 40..<96)], count: 150, sceneCuts: [40, 96])
        for frame in 40..<40 + blurry { clip.clarity[frame] = 0.3 }
        for frame in 96 - blurry..<96 { clip.clarity[frame] = 0.3 }
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("A cut nearby does not move an edge that the strokes show clearly", arguments: [-2, 2])
    func edgesNearShotCuts(offset: Int) {
        let clip = LumaClip(lines: [.init("They changed the lock again", 40..<96)], count: 150, sceneCuts: [40 + offset, 96 + offset])
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("Frames that a variable frame rate leaves out do not shift or shorten a line")
    func variableFrameRate() {
        // Repeated frames are gone: long holds inside the lines and before the second one, and every fifth frame.
        let kept: Set = [30, 90, 140]
        let clip = LumaClip(lines: [
            .init("Follow the river to the bridge", 30..<90), .init("Then turn left", 100..<140),
        ], count: 190, pan: 0, dropped: Set((40..<70).map(\.self) + (91..<100) + stride(from: 5, to: 185, by: 5)).subtracting(kept).subtracting([100]))
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("ffmpeg's frame notes give the exact time and shot cuts, however they are split")
    func frameInfo() {
        let notes = """
        frame:0    pts:41708   pts_time:0.041708
        lavfi.scene_score=0.000000
        frame:1    pts:1441440000 pts_time:1441.44
        lavfi.scene_score=0.300000
        frame:2    pts:NOPTS   pts_time:NOPTS
        lavfi.scene_score=0.299999

        """
        for size in [1, 7, 4_096] {
            var parser = LumaFrameInfoParser(), infos: [LumaFrameInfoParser.Info] = []
            var bytes = Array(notes.utf8)[...]
            while !bytes.isEmpty {
                parser.append(bytes.prefix(size))
                bytes = bytes.dropFirst(size)
                while let info = parser.next() { infos.append(info) }
            }
            #expect(infos.map(\.timestampMs) == [42, 1_441_440, nil])
            #expect(infos.map(\.startsShot) == [false, true, false])
        }
    }

    @Test("Other output around a frame note does not hide it")
    func frameNotesAmongNoise() {
        var parser = LumaFrameInfoParser()
        parser.append([UInt8](repeating: 0, count: 524_288))
        parser.append("frame:0    pts:41708   pts_time:0.041708\nlavfi.scene_score=0.5\nerror while decoding MB 3 7\n".utf8)
        parser.append("lavfi.scene_score=0.1\n".utf8)
        #expect(parser.next() == .init(timestampMs: 42, sceneScore: 0.5))
        #expect(parser.next() == .init(timestampMs: nil, sceneScore: 0.1), "A note without its first line has no time")
    }

    @Test("The timing stream keeps every frame and its own time")
    func streamArguments() throws {
        func filter(_ rate: Double, _ ranges: [ClosedRange<Int>] = []) throws -> String {
            let arguments = FFmpegStage1Pipeline.lumaStreamArguments(
                videoPath: "/a.mkv", zone: .defaultBottomZone, exclusionMasks: [], codedWidth: 1_920, codedHeight: 1_080,
                frameRate: rate, ranges: ranges
            )
            #expect(arguments.contains("passthrough"))
            return arguments[try #require(arguments.firstIndex(of: "-vf")) + 1]
        }
        let whole = try filter(24_000.0 / 1_001)
        #expect(whole.hasPrefix("select='gte(scene,0)',settb=1/1000000,metadata=mode=print:key=lavfi.scene_score:file=pipe\\\\:2:direct=1,crop="))
        #expect(!whole.contains("fps="), "A fixed rate would move the frames of a variable one")
        #expect(try filter(120).contains("prev_selected_t"), "Rates above 60 are thinned out")
        let parts = try filter(24, [1_000...2_500, 60_000...61_000])
        #expect(parts.hasPrefix("trim=end=61.001,select='gte(scene,0)*(between(t,1.000,2.500)+between(t,60.000,61.000))'"))

        // ffmpeg fails on a sum of more than 100 terms, which an episode with many signs would reach.
        let many = FFmpegStage1Pipeline.anyOf((0..<700).map { "t\($0)" })
        #expect(many.count { $0 == "t" } == 700)
        #expect(many.count { $0 == "(" } == many.count { $0 == ")" } && many.contains(")+("))
        #expect(many.components(separatedBy: CharacterSet(charactersIn: "()")).allSatisfy { $0.count { $0 == "+" } < 16 })
    }

    @Test("A line that OCR misses at first still starts on its first frame")
    func lateReading() {
        let clip = LumaClip(lines: [.init("Everything is ready for tonight", 20..<110, readings: ["", "", "", "Everything is ready for tonight"])], count: 160)
        clip.check(clip.refined(), tolerance: 0)
    }

    @Test("Moving text falls back to reading frames between the samples")
    func readerFallback() {
        let line = LumaClip.Line("Credits roll by", 26..<88)
        let clip = LumaClip(lines: [line], count: 120)
        let cues = clip.refined(boxes: false) { _, frame in
            (LumaClip.ms(line.frames.lowerBound)..<LumaClip.ms(line.frames.upperBound)).contains(frame.timestampMs)
        }
        clip.check(cues, tolerance: 0)
        // Without any way to look, the sampled times stay.
        let coarse = clip.refined(boxes: false)
        #expect(coarse.count == 1)
        #expect(coarse.first?.startMs == 1_250)
    }

    @Test("Every cue of a backlog is reported while it is resolved")
    func backlogReports() {
        let cues = (0..<40).map { index in
            ClusteredCue(
                startMs: index * 1_000, endMs: index * 1_000 + 500, startBracketLowMs: index * 1_000 - 250,
                endBracketHighMs: index * 1_000 + 750, representativeText: "Line \(index)", confidence: 1,
                sampleTimestampsMs: [index * 1_000]
            )
        }
        var reports: [Int] = []
        var refiner = SubtitleTimingRefiner(cues: cues, fps: 24, onResolve: { reports.append($0) })
        #expect(refiner.finish().count == 40)
        #expect(reports == Array(1...40))
    }

    @Test("Text rows ignore marks that only one reading has")
    func textRows() {
        func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double = 0.3) -> NormalizedTextBox {
            NormalizedTextBox(x: x, y: y, width: width, height: height)
        }
        let rows = SubtitleStrokeTemplate.textRows(in: [
            [box(0.2, 0.6, 0.6), box(0.02, 0.1, 0.05)], [box(0.2, 0.61, 0.25), box(0.5, 0.6, 0.3)], [box(0.21, 0.6, 0.6)],
        ])
        #expect(rows.count == 1)
        #expect(abs(rows[0].x - 0.2) < 0.011 && abs(rows[0].maxX - 0.8) < 0.011)
    }
}
