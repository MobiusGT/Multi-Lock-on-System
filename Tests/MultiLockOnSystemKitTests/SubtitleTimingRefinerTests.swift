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
        for frame in 0..<count where !refiner.isComplete {
            let scene = scenes[sceneCuts.count { $0 <= frame }]
            let offset = frame * pan % 640
            var luma: [UInt8] = []
            luma.reserveCapacity(Self.width * Self.height)
            for y in 0..<Self.height { luma += scene[y * 1_280 + offset..<y * 1_280 + offset + Self.width] }
            for (index, line) in lines.enumerated() where line.frames.contains(frame) {
                let edge = min(frame - line.frames.lowerBound + 1, line.frames.upperBound - frame)
                let alpha = line.fade > 0 ? min(1, Double(edge) / Double(line.fade + 1)) : 1
                for pixel in drawings[index].pixels {
                    let cover = pixel.cover * alpha
                    luma[pixel.index] = UInt8(Double(luma[pixel.index]) * (1 - cover) + pixel.fill * cover)
                }
            }
            refiner.consume(SubtitleLumaFrame(timestampMs: Self.ms(frame), width: Self.width, height: Self.height, luma: luma))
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
