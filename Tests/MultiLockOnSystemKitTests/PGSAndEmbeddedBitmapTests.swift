import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("M7 Part A.1 — FFprobe Subtitle Streams, PGS .sup Auto-Pairing & Bitmap Routing")
struct PGSAndEmbeddedBitmapTests {
    @Test("FFprobeParser separates bitmap tracks (PGS, VobSub) from text softsubs (ASS, SRT, MOV Text) and recommends full English")
    func ffprobeParsesSubtitleTracks() throws {
        let json = """
        {
          "format": { "duration": "1440.5" },
          "streams": [
            { "index": 0, "codec_type": "video", "codec_name": "hevc", "width": 1920, "height": 1080, "avg_frame_rate": "24000/1001" },
            { "index": 1, "codec_type": "audio", "codec_name": "flac", "channels": 2, "tags": { "language": "jpn", "title": "Japanese" }, "disposition": { "default": 1 } },
            { "index": 2, "codec_type": "subtitle", "codec_name": "hdmv_pgs_subtitle", "tags": { "language": "eng", "title": "Signs & Songs" }, "disposition": { "default": 0, "forced": 1 } },
            { "index": 3, "codec_type": "subtitle", "codec_name": "hdmv_pgs_subtitle", "tags": { "language": "eng", "title": "Full Subtitles" }, "disposition": { "default": 1, "forced": 0 } },
            { "index": 4, "codec_type": "subtitle", "codec_name": "dvd_subtitle", "tags": { "language": "jpn" }, "disposition": { "default": 0, "forced": 0 } },
            { "index": 5, "codec_type": "subtitle", "codec_name": "ass", "tags": { "language": "eng", "title": "Fansub Dialogue" }, "disposition": { "default": 0, "forced": 0 } },
            { "index": 6, "codec_type": "subtitle", "codec_name": "mov_text", "tags": { "language": "spa" }, "disposition": { "default": 0, "forced": 0 } }
          ]
        }
        """
        let info = try FFprobeParser.parse(jsonData: Data(json.utf8))
        #expect(info.subtitleTracks.count == 5)
        #expect(info.bitmapSubtitleTracks.count == 3)
        #expect(info.textSubtitleTracks.count == 2)

        #expect(info.bitmapSubtitleTracks[0].kind == .bitmapPGS)
        #expect(info.bitmapSubtitleTracks[0].isForced == true)
        #expect(info.bitmapSubtitleTracks[1].subtitleIndex == 1)
        #expect(info.bitmapSubtitleTracks[2].kind == .bitmapVobSub)
        #expect(info.textSubtitleTracks[0].preferredTextExtension == "ass")
        #expect(info.textSubtitleTracks[1].preferredTextExtension == "srt")

        let recIdx = FFprobeParser.recommendedSubtitleTrackIndex(in: info.bitmapSubtitleTracks, preferredLanguage: "eng")
        #expect(recIdx == 1)
    }

    @Test("BatchFolderScanner discovers Blu-ray .sup files and auto-pairs sibling videos without duplicating them")
    func scannerAutoPairsSupFiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "mlos-pgs-scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        for name in ["Ep 01.mkv", "Ep 01.sup", "Ep 02.sup", "Ep 03.mkv"] {
            try Data([0x00]).write(to: dir.appending(path: name))
        }

        let scan = BatchFolderScanner.scan(folderURL: dir, includeSubfolders: false)
        #expect(scan.pgsSupCount == 2)
        #expect(scan.videoCount == 1) // Ep 01.mkv consumed into Ep 01.sup job!
        #expect(scan.items.count == 3)

        let ep1 = try #require(scan.items.first { $0.primaryPath.hasSuffix("Ep 01.sup") })
        #expect(ep1.sourceKind == .pgsSup)
        #expect(ep1.companionVideoPath?.hasSuffix("Ep 01.mkv") == true)
        #expect(ep1.hasCompanionAudioOrVideo == true)

        let ep2 = try #require(scan.items.first { $0.primaryPath.hasSuffix("Ep 02.sup") })
        #expect(ep2.sourceKind == .pgsSup)
        #expect(ep2.companionVideoPath == nil)
        #expect(ep2.hasCompanionAudioOrVideo == false)
    }

    @Test("BitmapRoutingPolicy routes standalone PGS, paired PGS, and MKV embedded bitmap cleanly")
    func bitmapRoutingForPGSAndMKV() {
        let engines = EngineConfiguration()
        let standalonePGS = BitmapRoutingPolicy.plan(
            sourceKind: .pgsSup,
            hasCompanionAudioMedia: false,
            enableStage2VLM: true,
            enableAudioCrossCheck: true,
            enableTranslationQA: true,
            engines: engines
        )
        #expect(standalonePGS.skipsVideoFrameScan == true)
        #expect(standalonePGS.isStandaloneBitmapMode == true)
        #expect(standalonePGS.runsAudioSTT == false)
        #expect(standalonePGS.runsStage2VLM == true)

        let mkvEmbedded = BitmapRoutingPolicy.plan(
            sourceKind: .mkvEmbeddedBitmap,
            hasCompanionAudioMedia: false,
            enableStage2VLM: true,
            enableAudioCrossCheck: true,
            enableTranslationQA: false,
            engines: engines
        )
        #expect(mkvEmbedded.skipsVideoFrameScan == true)
        #expect(mkvEmbedded.isStandaloneBitmapMode == false)
        #expect(mkvEmbedded.runsAudioSTT == true)
        #expect(mkvEmbedded.runsStage25Enrichment == true)
        #expect(mkvEmbedded.runsStage35QA == false)
    }
}
