import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("M7 Part B.2–B.3 — Job Cache Storage Manager & Softsub Extractor")
struct M7CacheAndSoftsubTests {
    @Test("purgeHeavyCache deletes audio.wav, raw PNG crops, contact sheets, and temp demux files while preserving manifests and JSON cues")
    func purgeHeavyCachePreservesStructuredOutputs() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-purge-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let mgr = StageCacheManager(rootDirectory: root)
        let jobUID = UUID()

        try mgr.saveStage1Cues(
            [CachedStage1Cue(index: 1, startMs: 1000, endMs: 3000, rawText: "Line one", cropFilename: "cue_0001.png")],
            fingerprint: "fp1",
            jobUID: jobUID
        )
        let cropsDir = mgr.stage1CropsDirectory(for: jobUID)
        try FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 16_384).write(to: cropsDir.appending(path: "cue_0001.png"))

        let stage1Dir = cropsDir.deletingLastPathComponent()
        try Data(repeating: 0xBB, count: 4_096).write(to: stage1Dir.appending(path: "extracted.sup"))

        let wavURL = mgr.stage15AudioURL(for: jobUID)
        try FileManager.default.createDirectory(at: wavURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xCC, count: 32_768).write(to: wavURL)

        let sheetsDir = mgr.jobDirectory(for: jobUID)
            .appending(path: "stage2", directoryHint: .isDirectory)
            .appending(path: "sheets", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sheetsDir, withIntermediateDirectories: true)
        try Data(repeating: 0xDD, count: 8_192).write(to: sheetsDir.appending(path: "sheet_001.png"))

        let beforeBytes = mgr.jobCacheSizeBytes(for: jobUID)
        #expect(beforeBytes >= 61_440)
        #expect(mgr.totalJobsCacheSizeBytes() == beforeBytes)

        let freed = mgr.purgeHeavyCache(for: jobUID)
        #expect(freed >= 61_440)
        #expect(!FileManager.default.fileExists(atPath: wavURL.path))
        #expect(!FileManager.default.fileExists(atPath: cropsDir.path))
        #expect(!FileManager.default.fileExists(atPath: sheetsDir.path))
        #expect(!FileManager.default.fileExists(atPath: stage1Dir.appending(path: "extracted.sup").path))

        // Structured JSON cues and manifest MUST survive intact!
        let reloadedCues = mgr.loadStage1Cues(jobUID: jobUID)
        #expect(reloadedCues?.count == 1)
        #expect(reloadedCues?.first?.rawText == "Line one")
        #expect(mgr.loadManifest(for: jobUID).record(for: .stage1CueDetection) != nil)
    }

    @Test("SoftsubExtractor uses -c:s copy for matching native ASS/SRT and converts mov_text/webvtt cleanly")
    func softsubFFmpegArguments() {
        let assTrack = SubtitleTrackInfo(streamIndex: 2, subtitleIndex: 0, codecName: "ass", languageCode: "eng")
        let assArgs = SoftsubExtractor.ffmpegArguments(inputPath: "/in.mkv", track: assTrack, outputPath: "/out.ass")
        #expect(assArgs.contains("-map"))
        #expect(assArgs.contains("0:s:0"))
        if let idx = assArgs.firstIndex(of: "-c:s") {
            #expect(assArgs[idx + 1] == "copy")
        } else {
            Issue.record("Missing -c:s flag")
        }

        let movTrack = SubtitleTrackInfo(streamIndex: 3, subtitleIndex: 1, codecName: "mov_text", languageCode: "eng")
        let srtArgs = SoftsubExtractor.ffmpegArguments(inputPath: "/in.mp4", track: movTrack, outputPath: "/out.srt")
        #expect(srtArgs.contains("0:s:1"))
        if let idx = srtArgs.firstIndex(of: "-c:s") {
            #expect(srtArgs[idx + 1] == "srt")
        } else {
            Issue.record("Missing -c:s flag")
        }
    }
}
