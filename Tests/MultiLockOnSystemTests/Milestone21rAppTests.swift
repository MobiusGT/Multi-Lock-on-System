import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MultiLockOnSystemKit
import os
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import MultiLockOnSystem

@Suite("Milestone 21r (S-182) Stage 1 Vision OCR Accuracy & Speedups (App)", .serialized)
struct Milestone21rAppTests {
    // MARK: - Synthetic Image Generators (Original CC0 Only)

    private static func makeHardsubCropImage(
        text: String,
        width: Int = 520,
        height: Int = 90,
        fontSize: CGFloat = 34,
        backgroundRGB: (CGFloat, CGFloat, CGFloat) = (0.12, 0.14, 0.18),
        textRGB: (CGFloat, CGFloat, CGFloat) = (1.0, 1.0, 1.0),
        outlineWidth: CGFloat = 4.0,
        outlineRGB: (CGFloat, CGFloat, CGFloat)? = (0.0, 0.0, 0.0),
        horizontalInset: CGFloat? = nil,
        noisyBackground: Bool = false
    ) throws -> (image: CGImage, rgba: Data) {
        let bytesPerRow = width * 4
        var buffer = Data(count: bytesPerRow * height)
        let img: CGImage = try buffer.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            ctx.setFillColor(CGColor(srgbRed: backgroundRGB.0, green: backgroundRGB.1, blue: backgroundRGB.2, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

            if noisyBackground {
                // Draw diagonal clutter stripes across the frame to challenge contrast separation
                for stripe in stride(from: -height, to: width + height, by: 14) {
                    ctx.setStrokeColor(CGColor(srgbRed: backgroundRGB.0 + 0.08, green: backgroundRGB.1 - 0.05, blue: backgroundRGB.2 + 0.06, alpha: 1.0))
                    ctx.setLineWidth(5)
                    ctx.move(to: CGPoint(x: stripe, y: 0))
                    ctx.addLine(to: CGPoint(x: stripe + height, y: height))
                    ctx.strokePath()
                }
            }

            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]))
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            let drawX = horizontalInset ?? (CGFloat(width) - bounds.width) / 2.0
            let drawY = (CGFloat(height) - bounds.height) / 2.0 - bounds.origin.y

            ctx.setLineJoin(.round)
            if let outlineRGB, outlineWidth > 0 {
                ctx.setTextDrawingMode(.stroke)
                ctx.setLineWidth(outlineWidth)
                ctx.setStrokeColor(CGColor(srgbRed: outlineRGB.0, green: outlineRGB.1, blue: outlineRGB.2, alpha: 1.0))
                ctx.textPosition = CGPoint(x: drawX, y: drawY)
                CTLineDraw(line, ctx)
            }
            ctx.setTextDrawingMode(.fill)
            ctx.setFillColor(CGColor(srgbRed: textRGB.0, green: textRGB.1, blue: textRGB.2, alpha: 1.0))
            ctx.textPosition = CGPoint(x: drawX, y: drawY)
            CTLineDraw(line, ctx)

            return try #require(ctx.makeImage())
        }
        return (img, buffer)
    }

    private static func writeTransparentBitmapPNG(
        text: String,
        to url: URL,
        width: Int = 320,
        height: Int = 72,
        fontName: String = "HelveticaNeue-Bold",
        fontSize: CGFloat = 32,
        glyphGray: CGFloat = 1.0,
        outlineGray: CGFloat? = 0.0
    ) throws {
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        let drawX = (CGFloat(width) - bounds.width) / 2.0
        let drawY = (CGFloat(height) - bounds.height) / 2.0 - bounds.origin.y

        ctx.setLineJoin(.round)
        if let outlineGray {
            ctx.setTextDrawingMode(.stroke)
            ctx.setLineWidth(4.0)
            ctx.setStrokeColor(CGColor(srgbRed: outlineGray, green: outlineGray, blue: outlineGray, alpha: 1.0))
            ctx.textPosition = CGPoint(x: drawX, y: drawY)
            CTLineDraw(line, ctx)
        }
        ctx.setTextDrawingMode(.fill)
        ctx.setFillColor(CGColor(srgbRed: glyphGray, green: glyphGray, blue: glyphGray, alpha: 1.0))
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)

        let image = try #require(ctx.makeImage())
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        try #require(CGImageDestinationFinalize(dest))
    }

    // MARK: - 1. Edge-Padded Hardsub Vision OCR & Box Remapping

    @Test("Crop padding preserves edge-touching quotes & exclamation marks and remaps boxes accurately")
    func edgePaddedHardsubOCRPreservesPunctuationAndBoxes() throws {
        // Place `"Wait!"` just 3 px from the left edge of a tight crop so edge padding prevents clipping
        let rendered = try Self.makeHardsubCropImage(
            text: "\"Wait!\"",
            width: 140,
            height: 60,
            fontSize: 32,
            horizontalInset: 3.0
        )
        let result = try Stage1Runner.recognizeText(
            in: rendered.image,
            recognitionLanguages: ["en-US"],
            customWords: []
        )
        #expect(result.text.contains("Wait!"), "Expected edge-touching punctuation preserved, got: \(result.text)")
        let firstBox = try #require(result.textBoxes.first)
        // Remapped box must stay near the unpadded left edge (not shifted inward by the 24 px border!)
        #expect(firstBox.x < 0.12, "Remapped x should be near left edge, got \(firstBox.x)")
        #expect(firstBox.maxX <= 1.0 && firstBox.maxY <= 1.0)
    }

    // MARK: - 2. Bitmap Matte/Upscale & Non-English Track Language Flow

    @Test("Stage1BitmapRunner mattes & upscales small transparent PNGs and honors non-English track language")
    func bitmapMatteUpscaleAndNonEnglishLanguage() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mls-21r-bmp-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Small transparent white-on-transparent English bitmap PNG (height = 68 < 200)
        let enURL = dir.appending(path: "en.png")
        try Self.writeTransparentBitmapPNG(text: "Stand by for launch!", to: enURL, width: 380, height: 68)
        let enRead = try Stage1BitmapRunner.recognizeBitmapPNG(at: enURL, languages: ["en-US"], customWords: [])
        #expect(CueClusterer.textSimilarity(enRead.text, "Stand by for launch!") >= 0.85, "Got: \(enRead.text)")

        // Small transparent dark-glyph PNG with no outline (tests contrasting light matte auto-selection)
        let darkURL = dir.appending(path: "dark.png")
        try Self.writeTransparentBitmapPNG(
            text: "Signal clear", to: darkURL, width: 320, height: 68, glyphGray: 0.05, outlineGray: nil
        )
        let darkRead = try Stage1BitmapRunner.recognizeBitmapPNG(at: darkURL, languages: ["en-US"], customWords: [])
        #expect(CueClusterer.textSimilarity(darkRead.text, "Signal clear") >= 0.85, "Got: \(darkRead.text)")

        // Non-English Japanese bitmap PNG recognized with track language "jpn" -> ["ja-JP"]
        let jpURL = dir.appending(path: "jp.png")
        try Self.writeTransparentBitmapPNG(
            text: "作戦開始", to: jpURL, width: 260, height: 76, fontName: "HiraginoSans-W6", fontSize: 38
        )
        let dummyLaunch = WorkerLaunchConfiguration(executablePath: "/usr/bin/true", arguments: [], workingDirectory: dir)
        let jpReq = Stage1BitmapRunRequest(
            jobUID: UUID(), sourceKind: .mkvEmbeddedBitmap, sourcePath: "/tmp/disc.mkv",
            subtitleTrackLanguage: "jpn", presetOCRLanguage: nil, customWords: ["作戦開始"],
            launchConfiguration: dummyLaunch, cacheRootDirectory: dir, stage1Fingerprint: "fp"
        )
        #expect(jpReq.resolvedVisionLanguages == ["ja-JP"])
        let jpRead = try Stage1BitmapRunner.recognizeBitmapPNG(
            at: jpURL, languages: jpReq.resolvedVisionLanguages, customWords: jpReq.customWords
        )
        #expect(jpRead.text.contains("作戦") || jpRead.text.contains("開始"), "Expected Japanese OCR, got: \(jpRead.text)")
    }

    // MARK: - 3. Conditional Contrast 2nd Pass

    @Test("Conditional contrast 2nd pass skips clean high-confidence reads and rescues low-contrast synthetic frames")
    func conditionalContrastSecondPassSkipsCleanAndRescuesLowContrast() throws {
        // 1. Clean high-contrast frame -> skips 2nd pass completely
        let clean = try Self.makeHardsubCropImage(text: "All systems nominal", width: 460, height: 90, fontSize: 34)
        let cleanCrop = CompositedCropResult(
            image: clean.image, rgbaData: clean.rgba, width: 460, height: 90,
            strategy: .sharpestFallback, sourceFrameCount: 1, motionScore: 0
        )
        let cleanOutcome = try Stage1Runner.recognizeCompositedCropWithConditionalContrast(
            crop: cleanCrop, recognitionLanguages: ["en-US"], customWords: []
        )
        #expect(!cleanOutcome.didRunSecondPass)
        #expect(CueClusterer.textSimilarity(cleanOutcome.result.text, "All systems nominal") >= 0.90)

        // 2. Cluttered low-contrast synthetic cue: high-contrast moving background bars across 3 source frames
        // with low-contrast steady text (delta ~20/255, thin dark shadow) so pass 1 is uncertain/empty and the
        // conditional SubtitleStrokeTemplate-guided 2nd pass attenuates non-stroke clutter and rescues the text.
        func makeClutteredFrame(phase: Int, textAlpha: CGFloat = 1.0) throws -> (image: CGImage, rgba: Data) {
            let width = 420, height = 90
            let bytesPerRow = width * 4
            var data = Data(count: bytesPerRow * height)
            let img: CGImage = try data.withUnsafeMutableBytes { raw in
                let ctx = try #require(CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ))
                ctx.setFillColor(CGColor(srgbRed: 0.45, green: 0.45, blue: 0.45, alpha: 1.0))
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

                // Moving high-contrast vertical & diagonal bars (0.04 and 0.96) across the frame
                for x in stride(from: -40 + phase * 11, to: width + 40, by: 16) {
                    let bright = ((x / 16) % 2) == 0
                    ctx.setStrokeColor(CGColor(gray: bright ? 0.96 : 0.04, alpha: 1.0))
                    ctx.setLineWidth(6)
                    ctx.move(to: CGPoint(x: x, y: 0))
                    ctx.addLine(to: CGPoint(x: x + 18, y: height))
                    ctx.strokePath()
                }

                // Draw low-contrast steady text over the cluttered frame
                let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 30, nil)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Target locked", attributes: [
                    .font: font,
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ]))
                let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
                let drawX = (CGFloat(width) - bounds.width) / 2.0
                let drawY = (CGFloat(height) - bounds.height) / 2.0 - bounds.origin.y
                ctx.setAlpha(textAlpha)
                ctx.setLineJoin(.round)
                ctx.setTextDrawingMode(.stroke)
                ctx.setLineWidth(4.0)
                ctx.setStrokeColor(CGColor(gray: 0.12, alpha: 1.0))
                ctx.textPosition = CGPoint(x: drawX, y: drawY)
                CTLineDraw(line, ctx)
                ctx.setTextDrawingMode(.fill)
                ctx.setFillColor(CGColor(gray: 0.90, alpha: 1.0))
                ctx.textPosition = CGPoint(x: drawX, y: drawY)
                CTLineDraw(line, ctx)
                return try #require(ctx.makeImage())
            }
            return (img, data)
        }

        // First verify the real conditional 2nd-pass path on an ultra-faint crop (~2/255 gray delta, 0.8% contrast)
        // where Pass 1 returns empty text and the conditional 2nd pass runs automatically and rescues the text!
        let faintWidth = 420, faintHeight = 90
        let faintBytesPerRow = faintWidth * 4
        var faintData = Data(count: faintBytesPerRow * faintHeight)
        let faintImg: CGImage = try faintData.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(
                data: raw.baseAddress, width: faintWidth, height: faintHeight, bitsPerComponent: 8, bytesPerRow: faintBytesPerRow,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            ctx.setFillColor(CGColor(gray: 125.0 / 255.0, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: 0, width: faintWidth, height: faintHeight))

            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 32, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Target locked", attributes: [
                .font: font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]))
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            let drawX = (CGFloat(faintWidth) - bounds.width) / 2.0
            let drawY = (CGFloat(faintHeight) - bounds.height) / 2.0 - bounds.origin.y
            ctx.setTextDrawingMode(.fill)
            ctx.setFillColor(CGColor(gray: 127.0 / 255.0, alpha: 1.0))
            ctx.textPosition = CGPoint(x: drawX, y: drawY)
            CTLineDraw(line, ctx)
            return try #require(ctx.makeImage())
        }
        let faintCrop = CompositedCropResult(
            image: faintImg, rgbaData: faintData, width: faintWidth, height: faintHeight,
            strategy: .sharpestFallback, sourceFrameCount: 1, motionScore: 0
        )
        let faintOutcome = try Stage1Runner.recognizeCompositedCropWithConditionalContrast(
            crop: faintCrop, recognitionLanguages: ["en-US"], customWords: []
        )
        #expect(faintOutcome.didRunSecondPass, "Expected conditional 2nd pass on ultra-faint low-contrast frame")
        #expect(CueClusterer.textSimilarity(faintOutcome.result.text, "Target locked") >= 0.80, "Rescued faint text: \(faintOutcome.result.text)")

        // Verify strokeContrastEnhancedImage with multi-frame SubtitleStrokeTemplate attenuates moving clutter
        // while keeping continuous non-binarized RGB values and readable text.
        let clutteredFrames = try [0, 1, 2, 3].map { try makeClutteredFrame(phase: $0) }
        let enhancedClutter = try #require(Stage1VisionSupport.strokeContrastEnhancedImage(
            rgba: clutteredFrames[0].rgba,
            width: 420,
            height: 90,
            sourceFramesRGBA: clutteredFrames.map(\.rgba)
        ))
        let enhancedRead = try Stage1Runner.recognizeText(
            in: enhancedClutter, recognitionLanguages: ["en-US"], customWords: []
        )
        #expect(CueClusterer.textSimilarity(enhancedRead.text, "Target locked") >= 0.80, "Rescued cluttered text: \(enhancedRead.text)")
    }

    // MARK: - 4. 4-Way Parallel Stage1BitmapRunner Determinism

    @Test("4-way parallel Stage1BitmapRunner matches sequential cue order and bounds concurrency to 4")
    func parallelBitmapRunnerMatchesSequentialOrder() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "mls-21r-par-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var items: [WorkerBitmapCueOutput] = []
        for idx in 1...12 {
            let name = String(format: "bmp_%04d.png", idx)
            let url = dir.appending(path: name)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
            items.append(WorkerBitmapCueOutput(
                index: idx,
                startMs: idx * 1_000,
                endMs: idx * 1_000 + 800,
                zone: idx % 3 == 0 ? "top" : "bottom",
                isTypeset: false,
                isForced: false,
                cropFilename: name,
                cropPath: url.path,
                typesetBounds: nil
            ))
        }

        let tracker = OSAllocatedUnfairLock(initialState: (active: 0, peak: 0))
        let progressCounts = OSAllocatedUnfairLock(initialState: [Int]())

        let (cues, wasCancelled) = try await Stage1BitmapRunner.recognizeDecodedBitmapCues(
            items,
            cropsDir: dir,
            languages: ["ja-JP"],
            customWords: ["Yohko"],
            recognize: { url, langs, words in
                tracker.withLock { state in
                    state.active += 1
                    if state.active > state.peak { state.peak = state.active }
                }
                defer { tracker.withLock { $0.active -= 1 } }
                // Stagger completion times inversely so later cues finish before earlier ones
                let num = Int(url.deletingPathExtension().lastPathComponent.suffix(4)) ?? 0
                usleep(UInt32((13 - num) * 3_000))
                return ("Cue \(num) [\(langs.joined(separator: ","))|\(words.joined(separator: ","))]", 0.95)
            },
            onProgress: { update in
                progressCounts.withLock { $0.append(update.scannedFrames) }
            }
        )

        #expect(!wasCancelled)
        #expect(cues.count == 12)
        // Exact deterministic sequential ordering preserved despite out-of-order completion!
        for (offset, cue) in cues.enumerated() {
            let expectedIndex = offset + 1
            #expect(cue.index == expectedIndex)
            #expect(cue.rawText == "Cue \(expectedIndex) [ja-JP|Yohko]")
            #expect(cue.startMs == expectedIndex * 1_000)
        }
        let peak = tracker.withLock { $0.peak }
        #expect(peak >= 2 && peak <= 4, "Expected 4-way bounded concurrency, got peak \(peak)")
        let reported = progressCounts.withLock { $0 }
        #expect(reported.last == 12)
    }

    // MARK: - 5. Dual-Zone Single-Decode & Batched compositeCrop Extraction (Real FFmpeg)

    @Test(
        "Dual-zone single-decode and batched compositeCrop extract exact cues with fewer FFmpeg calls",
        .enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil)
    )
    func dualZoneSingleDecodeAndBatchedCropExtraction() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21r-ff-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let url = root.appending(path: "dual.mkv")
        let lines: [HardsubFixture.Line] = [
            .init("First bottom cue", 15..<55),
            .init("Top lyric line", 28..<92, midY: 0.09),
            .init("Second bottom cue", 65..<105),
            .init("Third bottom cue", 115..<155),
            .init("Fourth bottom cue", 170..<210),
        ]
        let frames = 230

        let (times, extractedCues, batchStats) = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            let times = try HardsubFixture.write(
                to: url, frames: frames, lines: lines, pan: 2, codec: HardsubFixture.h264MKV
            )
            // End-to-end dual-zone single-decode scan + dual-zone cue-bracket timing + batched crop refinement
            let extracted = try await HardsubFixture.runStage1(url, frames: frames, root: root, topZone: true, language: "jpn")

            // Verify batched extraction over 4 bottom cues spawns only 1 FFmpeg process and matches single-cue output
            let request = Stage1RunRequest(
                jobUID: UUID(),
                videoPath: url.path,
                codedWidth: Int(HardsubFixture.size.width),
                codedHeight: Int(HardsubFixture.size.height),
                sampleAspectRatio: "1:1",
                frameRate: HardsubFixture.fps,
                durationSeconds: Double(frames) / HardsubFixture.fps,
                preset: ShowPresetSnapshot(
                    sourceLanguage: "jpn",
                    bottomZone: .defaultBottomZone,
                    hasTopZone: true,
                    topZone: .defaultTopZone,
                    exclusionMasks: [],
                    styleSampleFilenames: [],
                    timingRules: .default,
                    glossaryEntries: []
                ),
                engines: EngineConfiguration(),
                ffmpegPath: try #require(HardsubFixture.ffmpeg),
                cacheRootDirectory: root,
                stage1Fingerprint: "test-batch"
            )
            let bottomCues: [(index: Int, cue: ClusteredCue)] = [
                (0, ClusteredCue(zone: .bottom, startMs: times[15], endMs: times[55], startBracketLowMs: times[14], endBracketHighMs: times[56], representativeText: "First bottom cue", confidence: 0.9, sampleTimestampsMs: [times[20], times[35], times[50]])),
                (1, ClusteredCue(zone: .bottom, startMs: times[65], endMs: times[105], startBracketLowMs: times[64], endBracketHighMs: times[106], representativeText: "Second bottom cue", confidence: 0.9, sampleTimestampsMs: [times[70], times[85], times[100]])),
                (2, ClusteredCue(zone: .bottom, startMs: times[115], endMs: times[155], startBracketLowMs: times[114], endBracketHighMs: times[156], representativeText: "Third bottom cue", confidence: 0.9, sampleTimestampsMs: [times[120], times[135], times[150]])),
                (3, ClusteredCue(zone: .bottom, startMs: times[170], endMs: times[210], startBracketLowMs: times[169], endBracketHighMs: times[211], representativeText: "Fourth bottom cue", confidence: 0.9, sampleTimestampsMs: [times[175], times[190], times[205]])),
            ]
            let spawnCount = OSAllocatedUnfairLock(initialState: 0)
            let batched = Stage1Runner.extractBatchedCueCrops(
                items: bottomCues,
                zoneRect: .defaultBottomZone,
                exclusionMasks: [],
                maxVideoMs: times.last ?? 9_600,
                preferVideoToolbox: true,
                request: request,
                tempParentDir: root,
                processBox: ActiveProcessBox(),
                ffmpegSpawnCounter: spawnCount
            )
            let single0 = Stage1Runner.compositeCrop(
                timestampsMs: TemporalMedianCompositor.sampleTimestampsMs(startMs: times[15], endMs: times[55], maxFrames: 5),
                zoneRect: .defaultBottomZone,
                exclusionMasks: [],
                preferVideoToolbox: true,
                request: request,
                processBox: ActiveProcessBox()
            )
            let batch0Text = try batched[0].map {
                try Stage1Runner.recognizeText(in: $0.crop.image, recognitionLanguages: ["en-US"]).text
            } ?? ""
            let single0Text = try single0.map {
                try Stage1Runner.recognizeText(in: $0.image, recognitionLanguages: ["en-US"]).text
            } ?? ""
            return (
                times,
                extracted,
                (
                    spawns: spawnCount.withLock { $0 },
                    batchedCount: batched.count,
                    batch0W: batched[0]?.crop.width ?? 0,
                    single0W: single0?.width ?? 0,
                    batch0Text: batch0Text,
                    single0Text: single0Text
                )
            )
        }.value

        #expect(extractedCues.count == lines.count, "Extracted: \(extractedCues.map { "\($0.zone):\($0.rawText)" })")
        #expect(extractedCues.contains { $0.zone == .top && CueClusterer.textSimilarity($0.rawText, "Top lyric line") > 0.85 })
        #expect(extractedCues.filter { $0.zone == .bottom }.count == 4)
        if let first = extractedCues.first(where: { $0.zone == .bottom }) {
            #expect(abs(first.startMs - times[15]) <= 60 && abs(first.endMs - times[55]) <= 60)
        }

        // Batched extraction used <= 2 FFmpeg calls (1 VT attempt, or 1 fallback) instead of 4 separate spawns!
        #expect(batchStats.spawns <= 2 && batchStats.spawns >= 1)
        #expect(batchStats.batchedCount == 4)
        #expect(batchStats.batch0W == batchStats.single0W && batchStats.batch0W > 0)
        #expect(CueClusterer.textSimilarity(batchStats.batch0Text, batchStats.single0Text) >= 0.90)
    }

    // MARK: - 6. SwiftData ShowPreset Migration, Undo, Bundle Round-Trip & Zero Glossary Cache Churn

    @MainActor
    @Test("ShowPreset defaults subtitleOCRLanguage to nil, supports undo, round-trips bundles/archives, and keeps Stage 1 cache invariant to glossary edits")
    func showPresetMigrationUndoAndCacheBehavior() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-21r-sd-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(url: root.appending(path: "test.store"))
        )
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.mainUndoManager = undo

        let preset = ShowPreset(name: "Test Show", sourceLanguage: "jpn")
        #expect(preset.subtitleOCRLanguageRaw == nil)
        #expect(preset.subtitleOCRLanguage == nil)
        model.container.mainContext.insert(preset)
        let job = ExtractionJob(title: "Ep 01", sourcePath: "/tmp/ep01.mkv", status: .queued, presetUID: preset.uid, presetName: preset.name)
        model.container.mainContext.insert(job)
        try model.container.mainContext.save()

        let initialFP = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1

        // Adding glossary terms must NOT change Stage 1 cache fingerprint
        preset.glossaryEntries = [ShowGlossaryEntry(term: "Hakuhoin"), ShowGlossaryEntry(term: "Yohko")]
        try model.container.mainContext.save()
        let afterGlossaryFP = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1
        #expect(afterGlossaryFP == initialFP)

        // Updating Subtitle OCR Language changes Stage 1 fingerprint and supports ⌘Z undo
        undo.beginUndoGrouping()
        model.updatePresetSubtitleOCRLanguage(.bilingualEnJa, for: preset.uid, undoManager: undo)
        undo.endUndoGrouping()
        #expect(preset.subtitleOCRLanguage == .bilingualEnJa)
        let afterOCRLangFP = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1
        #expect(afterOCRLangFP != initialFP)

        // Bundle & ArchivedShowPreset round-trip preserve explicit OCR language
        let bundleData = try JSONEncoder().encode(preset.shareableBundle)
        let decodedBundle = try JSONDecoder().decode(ShowPresetBundle.self, from: bundleData)
        #expect(decodedBundle.subtitleOCRLanguage == .bilingualEnJa)

        let archived = ArchivedShowPreset(record: preset)
        #expect(archived.subtitleOCRLanguage == .bilingualEnJa)
        let restored = ShowPreset(archived: archived)
        #expect(restored.subtitleOCRLanguage == .bilingualEnJa)

        // Undo restores nil default cleanly
        undo.undo()
        #expect(preset.subtitleOCRLanguage == nil)
        #expect(StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)).stage1 == initialFP)
    }
}
