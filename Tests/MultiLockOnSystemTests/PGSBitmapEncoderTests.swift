import CoreGraphics
import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import PsychoFrame
import Testing

@Suite("12-21c-1 Pure-Swift Blu-ray PGS (.sup) Encoder & Round-Trip", .serialized)
struct PGSBitmapEncoderTests {

    // MARK: - PGSPaletteQuantizer

    @Test("Quantizer uses exact palette when unique colors <= 255 and reserves 0xFF for transparency")
    func quantizerExactPaletteAndTransparentReserve() throws {
        let width = 4
        let height = 2
        let bpr = width * 4
        var rgba = Data(count: height * bpr)
        let pixels: [(UInt8, UInt8, UInt8, UInt8)] = [
            (255, 255, 255, 255), // opaque white
            (0, 0, 0, 255),       // opaque black
            (255, 0, 0, 200),     // semi-transparent red
            (0, 0, 0, 0),         // transparent -> 0xFF
            (0, 128, 255, 255),   // blue
            (255, 255, 255, 255), // repeat white
            (42, 99, 11, 0),      // transparent with non-zero RGB -> still 0xFF
            (0, 0, 0, 255),       // repeat black
        ]
        for (idx, p) in pixels.enumerated() {
            rgba[idx * 4] = p.0
            rgba[idx * 4 + 1] = p.1
            rgba[idx * 4 + 2] = p.2
            rgba[idx * 4 + 3] = p.3
        }

        let result = try PGSPaletteQuantizer.quantize(
            straightRGBA8: rgba,
            width: width,
            height: height,
            bytesPerRow: bpr,
            canvasHeight: 1080
        )

        #expect(!result.usedMedianCut)
        // 4 unique visible colors (0...3) + 1 reserved transparent entry (0xFF)
        #expect(result.palette.count == 5)
        #expect(result.palette.last == PGSYCbCrAEntry(entryID: 0xFF, y: 16, cr: 128, cb: 128, alpha: 0))
        #expect(result.indices[3] == PGSPaletteQuantizer.transparentIndex)
        #expect(result.indices[6] == PGSPaletteQuantizer.transparentIndex)
        #expect(result.indices[0] == result.indices[5])
        #expect(result.indices[1] == result.indices[7])
        #expect(result.indices[0] != PGSPaletteQuantizer.transparentIndex)
    }

    @Test("Quantizer reduces > 255 unique colors via deterministic median-cut while keeping 0xFF transparent")
    func quantizerMedianCutReduction() throws {
        let width = 32
        let height = 20 // 640 pixels: 600 unique opaque colors + 40 transparent pixels
        let bpr = width * 4
        var rgba = Data(count: height * bpr)
        for i in 0..<(width * height) {
            if i < 40 {
                rgba[i * 4 + 3] = 0
            } else {
                let c = i - 40
                rgba[i * 4] = UInt8((c * 7) & 0xFF)
                rgba[i * 4 + 1] = UInt8((c * 13) & 0xFF)
                rgba[i * 4 + 2] = UInt8((c * 29) & 0xFF)
                rgba[i * 4 + 3] = UInt8(64 + (c % 192))
            }
        }

        let first = try PGSPaletteQuantizer.quantize(
            straightRGBA8: rgba,
            width: width,
            height: height,
            bytesPerRow: bpr,
            canvasHeight: 1080
        )
        let second = try PGSPaletteQuantizer.quantize(
            straightRGBA8: rgba,
            width: width,
            height: height,
            bytesPerRow: bpr,
            canvasHeight: 1080
        )

        #expect(first.usedMedianCut)
        #expect(first.palette.count == 256) // 255 visible (0...254) + 0xFF transparent
        #expect(first.palette == second.palette)
        #expect(first.indices == second.indices)

        let visibleEntries = first.palette.filter { $0.entryID != 0xFF }
        #expect(visibleEntries.count == 255)
        for entry in visibleEntries {
            #expect((16...235).contains(entry.y))
            #expect((16...240).contains(entry.cb))
            #expect((16...240).contains(entry.cr))
            #expect(entry.alpha >= 1)
        }
        for i in 0..<40 {
            #expect(first.indices[i] == 0xFF)
        }
        for i in 40..<(width * height) {
            #expect(first.indices[i] < 255)
        }
    }

    @Test("BT.709 HD vs BT.601 SD YCbCrA limited-range bounds and matrix distinction")
    func bt709VsBT601ColorMatrices() {
        #expect(PGSColorMatrix.forCanvasHeight(1080) == .bt709)
        #expect(PGSColorMatrix.forCanvasHeight(720) == .bt709)
        #expect(PGSColorMatrix.forCanvasHeight(480) == .bt601)

        let corners: [(UInt8, UInt8, UInt8)] = [
            (0, 0, 0), (255, 255, 255), (255, 0, 0), (0, 255, 0),
            (0, 0, 255), (255, 255, 0), (0, 255, 255), (255, 0, 255),
        ]
        for (r, g, b) in corners {
            for matrix in [PGSColorMatrix.bt709, PGSColorMatrix.bt601] {
                let entry = PGSPaletteQuantizer.rgbToYCbCrA(r: r, g: g, b: b, a: 255, matrix: matrix, entryID: 0)
                #expect((16...235).contains(entry.y))
                #expect((16...240).contains(entry.cb))
                #expect((16...240).contains(entry.cr))
                #expect(entry.alpha == 255)
            }
        }

        // Pure green has markedly higher luma under BT.709 (Kg=0.7152) than BT.601 (Kg=0.587).
        let green709 = PGSPaletteQuantizer.rgbToYCbCrA(r: 0, g: 255, b: 0, a: 255, matrix: .bt709, entryID: 1)
        let green601 = PGSPaletteQuantizer.rgbToYCbCrA(r: 0, g: 255, b: 0, a: 255, matrix: .bt601, entryID: 1)
        #expect(green709.y > green601.y + 20)

        // Pure white -> Y=235, Cb=128, Cr=128; pure black -> Y=16, Cb=128, Cr=128.
        let white = PGSPaletteQuantizer.rgbToYCbCrA(r: 255, g: 255, b: 255, a: 255, matrix: .bt709, entryID: 0)
        #expect(white.y == 235 && white.cb == 128 && white.cr == 128)
        let black = PGSPaletteQuantizer.rgbToYCbCrA(r: 0, g: 0, b: 0, a: 255, matrix: .bt709, entryID: 0)
        #expect(black.y == 16 && black.cb == 128 && black.cr == 128)
    }

    // MARK: - PGSRLEEncoder & Multi-Packet ODS Fragmentation

    @Test("RLE encodes short/long index-0 runs, short/long color runs, direct bytes, and EOL accurately")
    func rleEncodingOpcodesAndRoundTrip() throws {
        // Row 0 (width 200): 5×idx0, 70×idx0, 1×idx5, 2×idx6, 10×idx7, 112×idx0xFF
        var row0: [UInt8] = []
        row0 += Array(repeating: 0, count: 5)
        row0 += Array(repeating: 5, count: 1)
        row0 += Array(repeating: 0, count: 70)
        row0 += Array(repeating: 6, count: 2)
        row0 += Array(repeating: 7, count: 10)
        row0 += Array(repeating: 0xFF, count: 112)
        #expect(row0.count == 200)

        // Row 1 (width 200): 200×idx3
        let row1 = Array(repeating: UInt8(3), count: 200)
        let combined = row0 + row1

        let encoded = PGSRLEEncoder.encode(indices: combined, width: 200, height: 2)
        let bytes = Array(encoded)

        // Exact prefix verification:
        // 5×0 -> 00 05
        // 1×5 -> 05
        // 70×0 -> 00 40 46 (0x40 | (70>>8), 70 & 0xFF)
        // 2×6 -> 06 06
        // 10×7 -> 00 8A 07 (0x80 | 10, 7)
        // 112×0xFF -> 00 C0 70 FF (0xC0 | (112>>8), 112 & 0xFF, 0xFF)
        // EOL -> 00 00
        let expectedRow0: [UInt8] = [
            0x00, 0x05,
            0x05,
            0x00, 0x40, 0x46,
            0x06, 0x06,
            0x00, 0x8A, 0x07,
            0x00, 0xC0, 0x70, 0xFF,
            0x00, 0x00,
        ]
        #expect(Array(bytes.prefix(expectedRow0.count)) == expectedRow0)

        // Decode full RLE stream with a Blu-ray spec decoder and verify exact pixel equality.
        let decoded = try decodePGSRLE(encoded, width: 200, height: 2)
        #expect(decoded == combined)
    }

    @Test("Multi-packet ODS fragmentation splits > 65,515-byte RLE payloads into 0x80 / 0x00 / 0x40 packets")
    func multiPacketODSFragmentation() throws {
        // High-entropy checkerboard with distinct non-zero indices forces ~1 byte per pixel (~150 KB RLE).
        let width = 500
        let height = 300
        var indices = [UInt8](repeating: 1, count: width * height)
        for i in indices.indices {
            indices[i] = UInt8(1 + (i % 250))
        }

        let rle = PGSRLEEncoder.encode(indices: indices, width: width, height: height)
        #expect(rle.count > PGSRLEEncoder.maxSegmentPayloadLength * 2)

        let packets = try PGSRLEEncoder.fragmentODSPayloads(
            objectID: 1,
            objectVersion: 0,
            width: UInt16(width),
            height: UInt16(height),
            rleData: rle
        )
        #expect(packets.count >= 3)
        for packet in packets {
            #expect(packet.count <= PGSRLEEncoder.maxSegmentPayloadLength)
        }

        // Verify sequence flags: first=0x80, middle=0x00, last=0x40
        #expect(packets.first?[3] == 0x80)
        for mid in packets.dropFirst().dropLast() {
            #expect(mid[3] == 0x00)
        }
        #expect(packets.last?[3] == 0x40)

        // Verify 24-bit object_data_length == rle.count + 4 and byte-exact reassembly.
        let first = packets[0]
        let declaredLen = (Int(first[4]) << 16) | (Int(first[5]) << 8) | Int(first[6])
        #expect(declaredLen == rle.count + 4)

        var reassembled = Data()
        reassembled.append(first.dropFirst(11))
        for cont in packets.dropFirst() {
            reassembled.append(cont.dropFirst(4))
        }
        #expect(reassembled == rle)
    }

    // MARK: - PGSStreamEncoder

    @Test("90 kHz RationalTime conversion is exact on 23.976 fps (24000/1001) without Double drift")
    func exact90kHzRationalTimeConversion() throws {
        // 24 frames at 24000/1001 fps = 24 * 1001 / 24000 s = 1.001 s = exactly 90,090 ticks at 90 kHz.
        #expect(try PGSStreamEncoder.pts90k(value: 24 * 1_001, timescale: 24_000) == 90_090)
        // 4 frames at 24000/1001 fps = 4004 / 24000 s = exactly 15,015 ticks.
        #expect(try PGSStreamEncoder.pts90k(value: 4 * 1_001, timescale: 24_000) == 15_015)
        // 1000 seconds at 24000/1001 (24,000 frames = 1001.000 s) = exactly 90,090,000 ticks.
        #expect(try PGSStreamEncoder.pts90k(value: 24_000 * 1_001, timescale: 24_000) == 90_090_000)
        // Milliseconds: 12,345 ms = 1,111,050 ticks.
        #expect(try PGSStreamEncoder.pts90k(value: 12_345, timescale: 1_000) == 1_111_050)

        // All 8 Blu-ray PCS frame-rate codes map cleanly to 0x10...0x80.
        let expectedCodes: [(PGSFrameRate, UInt8)] = [
            (.fps23_976, 0x10), (.fps24, 0x20), (.fps25, 0x30), (.fps29_97, 0x40),
            (.fps30, 0x50), (.fps50, 0x60), (.fps59_94, 0x70), (.fps60, 0x80),
        ]
        for (rate, code) in expectedCodes {
            #expect(rate.pcsCode == code)
        }
    }

    @Test("Stream encoder emits PG magic, 2-object split from disjoint activeRegions, forced flag, and clear-screen display set")
    func streamEncoderTwoObjectSplitForcedAndClearScreen() throws {
        // Canvas 1920x1080; bounding box spans top sign (y=40..80) + bottom dialogue (y=960..1020)
        let boxX: UInt16 = 200
        let boxY: UInt16 = 40
        let boxW: UInt16 = 400
        let boxH: UInt16 = 980 // 40..1020
        let bpr = Int(boxW) * 4
        var rgba = Data(count: Int(boxH) * bpr)

        // Paint top sign at local y = 0..<40, x = 0..<160 (canvas 200..360, 40..80)
        for y in 0..<40 {
            for x in 0..<160 {
                let off = y * bpr + x * 4
                rgba[off] = 255; rgba[off + 1] = 220; rgba[off + 2] = 40; rgba[off + 3] = 255
            }
        }
        // Paint bottom dialogue at local y = 920..<980, x = 0..<400 (canvas 200..600, 960..1020)
        for y in 920..<980 {
            for x in 0..<400 {
                let off = y * bpr + x * 4
                rgba[off] = 255; rgba[off + 1] = 255; rgba[off + 2] = 255; rgba[off + 3] = 255
            }
        }

        let frame = PGSRasterInputFrame(
            startPts90k: 90_000,   // 1.0 s
            endPts90k: 270_000,    // 3.0 s
            canvasWidth: 1_920,
            canvasHeight: 1_080,
            placementX: boxX,
            placementY: boxY,
            width: boxW,
            height: boxH,
            activeRegions: [
                (x: 200, y: 40, width: 160, height: 40),
                (x: 200, y: 960, width: 400, height: 60),
            ],
            isEmpty: false,
            straightRGBA8: rgba,
            bytesPerRow: bpr,
            isForced: true
        )

        let supData = try PGSStreamEncoder.encode(frames: [frame], frameRate: .fps23_976)
        let segments = try parsePGSegments(supData)

        // Expect 2 Display Sets:
        // DS 1 (at 90,000): PCS (2 objects, forced=0x40), WDS (2 windows), PDS, ODS(0), ODS(1), END
        // DS 2 (at 270,000): PCS (0 objects), WDS (0 windows), END
        let pcsSegments = segments.filter { $0.type == 0x16 }
        #expect(pcsSegments.count == 2)
        #expect(pcsSegments[0].pts == 90_000)
        #expect(pcsSegments[0].payload[4] == PGSFrameRate.fps23_976.pcsCode)
        #expect(pcsSegments[0].payload[7] == 0x80) // Epoch Start
        #expect(pcsSegments[0].payload[10] == 2)   // 2 composition objects
        #expect(pcsSegments[0].payload[14] == 0x40) // object 0 forced flag
        #expect(pcsSegments[0].payload[22] == 0x40) // object 1 forced flag

        // Clear-screen Display Set at 270,000
        #expect(pcsSegments[1].pts == 270_000)
        #expect(pcsSegments[1].payload[10] == 0)

        let wdsSegments = segments.filter { $0.type == 0x17 }
        #expect(wdsSegments.count == 2)
        #expect(wdsSegments[0].payload[0] == 2) // 2 windows
        #expect(wdsSegments[1].payload[0] == 0) // clear-screen 0 windows

        let odsSegments = segments.filter { $0.type == 0x15 }
        #expect(odsSegments.count == 2)
        let objectIDs = odsSegments.map { (UInt16($0.payload[0]) << 8) | UInt16($0.payload[1]) }
        #expect(objectIDs == [0, 1])

        let endSegments = segments.filter { $0.type == 0x80 }
        #expect(endSegments.count == 2)
    }

    @Test("Stream encoder rejects canvases > 3840x2160 and out-of-bounds placement")
    func streamEncoderRejectsInvalidCanvasAndBounds() {
        let oversized = PGSRasterInputFrame.empty(
            startPts90k: 0,
            canvasWidth: 4_096,
            canvasHeight: 2_160
        )
        #expect(throws: PGSEncoderError.canvasExceedsBluRayLimit(width: 4_096, height: 2_160)) {
            _ = try PGSStreamEncoder.encode(frames: [oversized])
        }

        let overflowing = PGSRasterInputFrame(
            startPts90k: 0,
            canvasWidth: 1_920,
            canvasHeight: 1_080,
            placementX: 1_900,
            placementY: 1_000,
            width: 40,
            height: 40,
            isEmpty: false,
            straightRGBA8: Data(count: 40 * 40 * 4),
            bytesPerRow: 40 * 4
        )
        #expect(throws: PGSEncoderError.self) {
            _ = try PGSStreamEncoder.encode(frames: [overflowing])
        }
    }

    @Test("Animated tag detector distinguishes static scripts from animated ASS tags")
    func animatedTagDetectorAccuracy() {
        let staticASS = """
        [Script Info]
        ScriptType: v4.00+
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:00.00,0:00:02.00,Default,,0,0,0,,{\\fad(100,100)}Ignored comment
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\an8\\i1}Static top italic line
        """
        #expect(!PGSScriptAnimationDetector.containsAnimatedTags(staticASS))
        #expect(PGSScriptAnimationDetector.estimateDistinctEventSpanCount(staticASS) == 2)

        for tag in ["\\fad(150,150)", "\\fade(255,0,255,0,200,800,1000)", "\\move(10,10,100,100)", "\\t(\\alpha&HFF&)", "\\k40", "\\kf50", "\\ko25"] {
            let animated = "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\(tag)}Hello"
            #expect(PGSScriptAnimationDetector.containsAnimatedTags(animated), "Expected \(tag) to trigger frame-accurate mode")
        }
    }

    @Test("MasteringOperationsEngine resolves single .sup, Dual .eng.sup/.enm.sup, and Track Builder .sup targets")
    func masteringExportPlanResolvesPGSTargets() throws {
        let dir = URL(fileURLWithPath: "/tmp/mls-pgs-plan-test", isDirectory: true)
        let baseCue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Hello, Haru-kun!")
        let signCue = ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 6_000, text: "SCHOOL GATE", isTypeset: true)

        // 1. Standalone single .sup
        let singlePlan = MasteringOperationsEngine.buildExportPlan(
            MasteringExportPlanRequest(
                directory: dir,
                format: .pgsSUP,
                stem: "Episode_01"
            ),
            fileExists: { _ in false }
        )
        #expect(singlePlan.supTargets.map(\.filename) == ["Episode_01.en.sup"])

        // 2. Dual Honorifics .eng.sup + .enm.sup
        let analysis = try HonorificsExportEngine().analyze([HonorificsExportCue(baseCue)])
        let dualPlan = MasteringOperationsEngine.buildExportPlan(
            MasteringExportPlanRequest(
                directory: dir,
                format: .pgsSUP,
                dualHonorificTracks: analysis.tracks,
                stem: "Episode_01"
            ),
            fileExists: { _ in false }
        )
        #expect(dualPlan.hasDualHonorifics)
        #expect(dualPlan.supTargets.map(\.filename) == ["Episode_01.eng.sup", "Episode_01.enm.sup"])

        // 3. Track Builder (Signs & Songs + Signs Only)
        let builtTracks = try SubtitleTrackBuilderEngine.buildTracks(
            [.englishFullDialogue, .englishSignsAndSongs, .englishSignsOnly],
            from: [
                TrackBuilderCueInput(cue: baseCue),
                TrackBuilderCueInput(cue: signCue),
            ]
        )
        let trackPlan = MasteringOperationsEngine.buildExportPlan(
            MasteringExportPlanRequest(
                directory: dir,
                format: .pgsSUP,
                outputTracks: builtTracks,
                stem: "Episode_01"
            ),
            fileExists: { _ in false }
        )
        #expect(trackPlan.supTargets.map(\.filename) == [
            "Episode_01.eng.sup",
            "Episode_01.eng.signs_songs.sup",
            "Episode_01.eng.signs.sup",
        ])
    }

    // MARK: - End-to-End PsychoFrame v0.4.2 Round-Trip Test

    @Test("End-to-end ASS -> rasterizeASSBitmaps -> .sup -> extractAllBitmapSubtitles round-trip")
    func endToEndPsychoFramePGSRoundTrip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "mls-pgs-roundtrip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let supURL = tempDir.appending(path: "episode_01.sup", directoryHint: .notDirectory)

        // 2-cue script:
        // Span 1 (1.00s - 3.00s): simultaneous Top (\an8) sign + Bottom dialogue -> exercises 2-object activeRegions split!
        // Span 2 (4.50s - 6.50s): single bright red-gold bottom cue -> exercises clear-screen gap + BT.709 color fidelity!
        let assScript = """
        [Script Info]
        Title: PGS Round-Trip Test
        ScriptType: v4.00+
        WrapStyle: 0
        ScaledBorderAndShadow: yes
        YCbCr Matrix: TV.709
        PlayResX: 1920
        PlayResY: 1080
        LayoutResX: 1920
        LayoutResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Helvetica Neue,64,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,1,3.0,1.5,2,72,72,48,1
        Style: Top,Helvetica Neue,56,&H0000D7FF,&H000000FF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,1,3.0,1.0,8,72,72,48,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 1,0:00:01.00,0:00:03.00,Top,Sign,0,0,0,,{\\an8}CHAPTER ONE
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,Hero,0,0,0,,Good morning, everyone!
        Dialogue: 0,0:00:04.50,0:00:06.50,Default,Hero,0,0,0,,{\\c&H2040FF&}This is a pure-Swift PGS subtitle.
        """

        let encodeResult = try await ASSRasterToPGSService.encodeASSToSUP(
            script: assScript,
            outputURL: supURL,
            options: PGSEncodeOptions(resolution: .hd1080, frameRate: .fps23_976, animationMode: .auto)
        )

        #expect(!encodeResult.usedFrameAccurateMode)
        #expect(encodeResult.visibleFrameCount == 2)
        #expect(encodeResult.displaySetCount == 4) // Show 1s, Clear 3s, Show 4.5s, Clear 6.5s
        #expect(encodeResult.byteCount > 0)
        #expect(FileManager.default.fileExists(atPath: supURL.path))

        // Round-trip the generated .sup right back through PsychoFrameTools.extractAllBitmapSubtitles!
        let extracted = try await PsychoFrameTools.extractAllBitmapSubtitles(
            BitmapSubtitleExtractionRequest(source: .file(supURL))
        )

        #expect(extracted.cues.count == 2)

        // Cue 1: 1.0s -> 3.0s with simultaneous Top + Bottom objects
        let cue1 = extracted.cues[0]
        #expect(cue1.canvasSize == VideoSize(width: 1_920, height: 1_080))
        #expect(abs(secondsOf(cue1.startTime) - 1.0) <= 0.05)
        let cue1End = try #require(cue1.endTime)
        #expect(abs(secondsOf(cue1End) - 3.0) <= 0.05)
        #expect(cue1.objects.count == 2)

        for obj in cue1.objects {
            #expect(obj.placementRect.width > 0)
            #expect(obj.placementRect.height > 0)
            #expect(hasVisibleNonTransparentPixels(obj.rgba))
        }
        // Verify top object sits in the upper third and bottom object sits in the lower third of 1080p.
        let ys = cue1.objects.map(\.placementRect.minY).sorted()
        #expect(ys[0] < 360)
        #expect(ys[1] > 720)

        // Cue 2: 4.5s -> 6.5s single object with vivid red-orange ink (confirming Cr/Cb order isn't swapped)
        let cue2 = extracted.cues[1]
        #expect(cue2.canvasSize == VideoSize(width: 1_920, height: 1_080))
        #expect(abs(secondsOf(cue2.startTime) - 4.5) <= 0.05)
        let cue2End = try #require(cue2.endTime)
        #expect(abs(secondsOf(cue2End) - 6.5) <= 0.05)
        #expect(cue2.objects.count == 1)
        let obj2 = cue2.objects[0]
        #expect(obj2.placementRect.width > 0 && obj2.placementRect.height > 0)
        #expect(hasVisibleNonTransparentPixels(obj2.rgba))

        // Verify red channel dominates blue on `{\c&H2040FF&}` (R=255, G=64, B=32) so Cr/Cb ordering is proven exact.
        var redDominantPixels = 0
        obj2.rgba.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in stride(from: 0, to: obj2.rgba.count, by: 4) {
                let r = Int(ptr[i])
                let b = Int(ptr[i + 2])
                let a = Int(ptr[i + 3])
                if a > 200 && r > 180 && r > b + 100 {
                    redDominantPixels += 1
                }
            }
        }
        #expect(redDominantPixels > 50)
    }

    @Test("End-to-end Dual Honorifics .eng.sup + .enm.sup export via ExportContext.exportMastered decodes cleanly")
    func endToEndDualHonorificsPGSExport() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "mls-pgs-dual-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Good morning, Haru-kun!"),
            ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 6_000, text: "Wait for me, Aki-san!"),
        ]
        var context = ExportContext(
            id: UUID(),
            isComparison: true,
            sourcePath: "",
            mediaPath: "",
            trackPath: nil,
            revisions: [],
            chapters: [],
            hasOrderedChapters: false,
            durationMs: 10_000,
            honorificsPolicy: HonorificsPolicy.flagMismatches.rawValue,
            glossary: [],
            presetUID: nil,
            glossaryEntries: [],
            sceneBoundaries: [],
            sceneCutsCacheDirectory: nil,
            opening: nil,
            ending: nil,
            options: SubtitleExportOptions(
                exportSRT: false,
                exportASS: false,
                exportVTT: false,
                exportPGSSUP: true,
                videoWidth: 1_280,
                videoHeight: 720,
                title: "Episode 01"
            ),
            table: ExportCueTable(rows: [], cues: cues)
        )
        context.options.assStyle = ASSStyleOptions(assFontName: "Helvetica Neue", assFontSize: 48)

        let mastering = ExportMasteringRequest(
            dualHonorifics: true,
            honorificsEngine: HonorificsExportEngine(),
            honorificsPolicy: .flagMismatches,
            includePGSSUP: true,
            pgsOptions: PGSEncodeOptions(resolution: .hd720, frameRate: .fps23_976, animationMode: .staticSpans)
        )

        let outcome = try await context.exportMastered(
            to: tempDir,
            format: .pgsSUP,
            injectTemplates: false,
            includeKaraoke: false,
            mastering: mastering,
            purgeCache: nil
        )

        #expect(outcome.supSidecars.count == 2)
        let filenames = outcome.supSidecars.map(\.url.lastPathComponent)
        #expect(filenames.contains(where: { $0.hasSuffix(".eng.sup") }))
        #expect(filenames.contains(where: { $0.hasSuffix(".enm.sup") }))

        for sidecar in outcome.supSidecars {
            let decoded = try await PsychoFrameTools.extractAllBitmapSubtitles(
                BitmapSubtitleExtractionRequest(source: .file(sidecar.url))
            )
            #expect(decoded.cues.count == 2)
            #expect(decoded.cues[0].canvasSize == VideoSize(width: 1_280, height: 720))
            #expect(decoded.cues.allSatisfy { !$0.objects.isEmpty && hasVisibleNonTransparentPixels($0.objects[0].rgba) })
        }
    }

    @Test("Auto animated tag mode uses frame-accurate distinctRenderedSpans on \\fad and round-trips through extractAllBitmapSubtitles")
    func endToEndAnimatedFadeRoundTrip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "mls-pgs-anim-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let supURL = tempDir.appending(path: "animated.sup", directoryHint: .notDirectory)
        let assScript = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1280
        PlayResY: 720
        LayoutResX: 1280
        LayoutResY: 720

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Helvetica Neue,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,1,2.0,1.0,2,48,48,36,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:01.50,Default,,0,0,0,,{\\fad(120,120)}Fading in and out
        """

        let encoded = try await ASSRasterToPGSService.encodeASSToSUP(
            script: assScript,
            outputURL: supURL,
            options: PGSEncodeOptions(resolution: .hd720, frameRate: .fps23_976, animationMode: .auto)
        )
        #expect(encoded.usedFrameAccurateMode)
        #expect(encoded.visibleFrameCount > 2)

        let extracted = try await PsychoFrameTools.extractAllBitmapSubtitles(
            BitmapSubtitleExtractionRequest(source: .file(supURL))
        )
        #expect(extracted.cues.count >= 2)
        #expect(extracted.cues.first?.canvasSize == VideoSize(width: 1_280, height: 720))
        #expect(extracted.cues.allSatisfy { !$0.objects.isEmpty && hasVisibleNonTransparentPixels($0.objects[0].rgba) })
    }

    // MARK: - Test Helpers

    private struct ParsedPGSegment {
        let pts: UInt32
        let dts: UInt32
        let type: UInt8
        let payload: Data
    }

    private func parsePGSegments(_ data: Data) throws -> [ParsedPGSegment] {
        var result: [ParsedPGSegment] = []
        var offset = data.startIndex
        while offset < data.endIndex {
            #expect(data.distance(from: offset, to: data.endIndex) >= 13)
            #expect(data[offset] == 0x50 && data[offset + 1] == 0x47) // "PG"
            let pts = (UInt32(data[offset + 2]) << 24)
                | (UInt32(data[offset + 3]) << 16)
                | (UInt32(data[offset + 4]) << 8)
                | UInt32(data[offset + 5])
            let dts = (UInt32(data[offset + 6]) << 24)
                | (UInt32(data[offset + 7]) << 16)
                | (UInt32(data[offset + 8]) << 8)
                | UInt32(data[offset + 9])
            let type = data[offset + 10]
            let size = (Int(data[offset + 11]) << 8) | Int(data[offset + 12])
            let payloadStart = offset + 13
            let payloadEnd = payloadStart + size
            #expect(payloadEnd <= data.endIndex)
            result.append(ParsedPGSegment(pts: pts, dts: dts, type: type, payload: Data(data[payloadStart..<payloadEnd])))
            offset = payloadEnd
        }
        return result
    }

    private func decodePGSRLE(_ rle: Data, width: Int, height: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(width * height)
        var i = rle.startIndex
        var lineCount = 0
        var linePixels = 0

        while i < rle.endIndex && lineCount < height {
            let b0 = rle[i]
            i += 1
            if b0 != 0 {
                out.append(b0)
                linePixels += 1
                continue
            }
            let flags = rle[i]
            i += 1
            if flags == 0 {
                #expect(linePixels == width)
                lineCount += 1
                linePixels = 0
                continue
            }
            var run = Int(flags & 0x3F)
            if (flags & 0x40) != 0 {
                run = (run << 8) | Int(rle[i])
                i += 1
            }
            let color: UInt8
            if (flags & 0x80) != 0 {
                color = rle[i]
                i += 1
            } else {
                color = 0
            }
            out.append(contentsOf: repeatElement(color, count: run))
            linePixels += run
        }
        #expect(lineCount == height)
        return out
    }

    private func secondsOf(_ time: RationalTime) -> Double {
        guard time.timescale > 0 else { return 0 }
        return Double(time.value) / Double(time.timescale)
    }

    private func hasVisibleNonTransparentPixels(_ rgba: Data) -> Bool {
        rgba.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            for i in stride(from: 3, to: rgba.count, by: 4) {
                if ptr[i] > 0 { return true }
            }
            return false
        }
    }
    @Test("A2-02 and A2-26 protect SUP input and refuse empty raster streams")
    func protectedSUP() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Disc.sup")
        let frame = PGSRasterInputFrame(startPts90k: 1, endPts90k: 9_000, canvasWidth: 1920, canvasHeight: 1080,
                                        placementX: 2, placementY: 2, width: 1, height: 1, isEmpty: false,
                                        straightRGBA8: Data([255, 255, 255, 255]), bytesPerRow: 4)
        let bytes = try PGSStreamEncoder.encode(frames: [frame])
        try bytes.write(to: url)
        let plan = MasteringOperationsEngine.buildExportPlan(.init(
            directory: root, protectedInputURLs: [url], sourceVideoURL: root.appending(path: "companion.mkv"),
            format: .combined, includePGSSUP: true, stem: "Disc"
        ))
        #expect(plan.sourceMediaCollisions == [url])
        #expect(throws: SubtitleExportError.self) {
            try ExportFileSafety.validate(plan.targets.map(\.url), protecting: [url])
        }
        await #expect(throws: SubtitleExportError.self) {
            _ = try await ASSRasterToPGSService.encodeASSToSUP(script: "", outputURL: url, protecting: [url])
        }
        let cue = ExportableSubtitleCue(index: 1, startMs: 1, endMs: 1000, text: "Visible")
        let context = ExportContext(
            id: UUID(), isComparison: false, sourcePath: url.path, mediaPath: root.appending(path: "movie.mkv").path,
            trackPath: nil, revisions: [], chapters: [], hasOrderedChapters: false, durationMs: 2000,
            honorificsPolicy: "keep", glossary: [], presetUID: nil, glossaryEntries: [], sceneBoundaries: [],
            sceneCutsCacheDirectory: nil, opening: nil, ending: nil,
            options: .init(exportSRT: true, exportASS: true, exportPGSSUP: true), table: .init(rows: [], cues: [cue])
        )
        await #expect(throws: SubtitleExportError.self) {
            _ = try await context.exportMastered(to: root, format: .combined, injectTemplates: false,
                                                includeKaraoke: false, mastering: .init(), purgeCache: nil)
        }
        let blank = PGSRasterInputFrame.empty(startPts90k: 0, canvasWidth: 1920, canvasHeight: 1080)
        for sequence in [[], [blank, blank]] {
            let stream = AsyncStream<PGSRasterInputFrame> { continuation in
                for item in sequence { continuation.yield(item) }
                continuation.finish()
            }
            await #expect(throws: PGSEncoderError.noVisibleSubtitles) {
                _ = try await ASSRasterToPGSService.writeFrames(stream, to: url)
            }
            #expect(try Data(contentsOf: url) == bytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Disc.sup"])
        }
    }

}
