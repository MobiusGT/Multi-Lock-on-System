import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20n-QA3 • Stage 1.5 Subtitle Windowing, OP/ED+Karaoke Romaji Import & Stage Resize")
struct LiveQA3KitTests {
    // MARK: - A. Subtitle-Windowed Stage 1.5 STT

    @Test("Subtitle windows pad ±300 ms, clamp to media duration, merge gaps <= 800 ms, cap <= 26 s, and skip non-dialogue gaps")
    func subtitleWindowPlanning() throws {
        let cues = [
            // Clamps padStart to 0 -> [0, 2300]
            WorkerSubtitleCueSpan(cueID: "c1", startMs: 100, endMs: 2_000),
            // Padded [2400, 5300]: gap 100 <= 800 -> merges with c1 -> [0, 5300]
            WorkerSubtitleCueSpan(cueID: "c2", startMs: 2_700, endMs: 5_000),
            // 90 s BGM / OP stretch skipped completely
            // Dense dialogue chain exceeding 26 s splits strictly <= 26_000 ms
            WorkerSubtitleCueSpan(cueID: "c3", startMs: 95_000, endMs: 105_000),
            WorkerSubtitleCueSpan(cueID: "c4", startMs: 105_400, endMs: 115_000),
            WorkerSubtitleCueSpan(cueID: "c5", startMs: 115_400, endMs: 124_000),
            // Single > 26 s cue near end of 200 s episode -> splits & clamps end to 200_000 ms
            WorkerSubtitleCueSpan(cueID: "c6", startMs: 165_000, endMs: 199_900),
        ]

        let windows = Stage15SubtitleWindowPlanner.buildWindows(from: cues.shuffled(), mediaDurationMs: 200_000)
        #expect(windows.count == 5)
        for (idx, window) in windows.enumerated() {
            #expect(window.windowIndex == idx)
            #expect(window.startMs >= 0 && window.endMs <= 200_000 && window.endMs > window.startMs)
            #expect(window.durationMs <= Stage15SubtitleWindowPlanner.maxWindowDurationMs)
        }
        #expect(windows[0].startMs == 0 && windows[0].endMs == 5_300 && windows[0].cueIDs == ["c1", "c2"])
        #expect(windows[1].startMs == 94_700 && windows[1].endMs == 115_300 && windows[1].cueIDs == ["c3", "c4"])
        #expect(windows[2].startMs == 115_100 && windows[2].endMs == 124_300 && windows[2].cueIDs == ["c5"])
        #expect(windows[3].startMs == 164_700 && windows[3].durationMs == 26_000 && windows[3].cueIDs == ["c6"])
        #expect(windows[4].endMs == 200_000 && windows[4].durationMs <= 26_000 && windows[4].cueIDs == ["c6"])

        // Zero cues returns empty (triggers full-audio fallback)
        #expect(Stage15SubtitleWindowPlanner.buildWindows(from: [], mediaDurationMs: 200_000).isEmpty)
    }

    @Test("PTS-anchored FFmpeg WAV extraction and sample-accurate PCM window slicing preserve exact timeline offsets")
    func ptsAnchoredWavAndWindowSlicing() throws {
        let args = AudioTrackExtractor.extractWavArguments(
            videoPath: "/tmp/ep.mkv",
            audioTrackIndex: 0,
            outputWavPath: "/tmp/out.wav"
        )
        #expect(args.contains("-af"))
        #expect(args.contains("aresample=async=1:first_pts=0"))

        // Build a synthetic 10 s 16 kHz mono PCM WAV and slice [2_500, 6_250]
        let dir = FileManager.default.temporaryDirectory.appending(path: "mlos-qa3-wav-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fullWAV = dir.appending(path: "full.wav")
        let sampleRate: UInt32 = 16_000
        let totalSamples = Int(sampleRate) * 10
        let pcm = Data(count: totalSamples * 2)
        var wav = Data()
        func le16(_ v: UInt16) { wav.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
        func le32(_ v: UInt32) { wav.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
        wav.append(contentsOf: "RIFF".utf8); le32(UInt32(36 + pcm.count))
        wav.append(contentsOf: "WAVE".utf8); wav.append(contentsOf: "fmt ".utf8)
        le32(16); le16(1); le16(1); le32(sampleRate); le32(sampleRate * 2); le16(2); le16(16)
        wav.append(contentsOf: "data".utf8); le32(UInt32(pcm.count)); wav.append(pcm)
        try wav.write(to: fullWAV)

        let sliceURL = dir.appending(path: "slice.wav")
        let actual = try #require(try AudioTrackExtractor.slicePCM16Wave(from: fullWAV, startMs: 2_500, endMs: 6_250, to: sliceURL))
        #expect(actual.actualStartMs == 2_500 && actual.actualEndMs == 6_250)
        let dur = try #require(AudioTrackExtractor.waveDurationSeconds(at: sliceURL))
        #expect(abs(dur - 3.75) < 0.005)
    }

    @Test("Window-scoped Stage 1.5 attachment does 1:1 direct attach for single-cue windows and tight overlap with zero cross-window bleed for multi-cue windows")
    func windowScopedAttachment() {
        let cues = [
            // Window 0 (single cue): [10_000, 12_000] -> padded [9_700, 12_300]
            WorkerSubtitleCueSpan(cueID: "solo", startMs: 10_000, endMs: 12_000),
            // Window 1 (multi cue): [40_000, 42_000], [42_500, 44_500], [45_000, 46_000] (silent sign)
            WorkerSubtitleCueSpan(cueID: "m1", startMs: 40_000, endMs: 42_000),
            WorkerSubtitleCueSpan(cueID: "m2", startMs: 42_500, endMs: 44_500),
            WorkerSubtitleCueSpan(cueID: "m3-silent", startMs: 45_000, endMs: 46_000),
            // Window 2 (single cue): [90_000, 92_000]
            WorkerSubtitleCueSpan(cueID: "late", startMs: 90_000, endMs: 92_000),
        ]

        let segments = [
            // Slightly shifted into safety pad of solo window (still 1:1 direct attach!)
            CachedSTTSegment(startMs: 9_750, endMs: 9_980, language: "jpn", text: "単独の台詞", romanized: "tandoku no serifu", windowIndex: 0),
            // Multi-cue window segments
            CachedSTTSegment(startMs: 40_100, endMs: 41_900, language: "jpn", text: "一番目", romanized: "ichibanme", windowIndex: 1),
            CachedSTTSegment(startMs: 42_600, endMs: 44_400, language: "jpn", text: "二番目", romanized: "nibanme", windowIndex: 1),
            // Late window segment
            CachedSTTSegment(startMs: 90_200, endMs: 91_800, language: "jpn", text: "最後の台詞", romanized: "saigo no serifu", windowIndex: 2),
        ]

        let aligned = Stage15SubtitleWindowAligner.align(cues: cues, segments: segments, mediaDurationMs: 120_000)
        #expect(aligned["solo"]?.original == "単独の台詞" && aligned["solo"]?.romanized == "tandoku no serifu")
        #expect(aligned["m1"]?.original == "一番目")
        #expect(aligned["m2"]?.original == "二番目")
        #expect(aligned["m3-silent"] == nil, "Silent cue inside multi-cue window must not steal neighbor speech")
        #expect(aligned["late"]?.original == "最後の台詞")
    }

    // MARK: - B. OP/ED + Karaoke Romaji Cue Import

    @Test("OP/ED Karaoke import strictly requires BOTH OP/ED and Karaoke tags and uses tagged Romaji rather than Stage 1.5 JP STT")
    func opedKaraokeStrictFilterAndRomajiPriority() {
        let opKara = SongTag(section: .op, isKaraoke: true)
        let opTrans = SongTag(section: .op, isKaraoke: false)
        let edKara = SongTag(section: .ed, isKaraoke: true)
        let edTrans = SongTag(section: .ed, isKaraoke: false)
        let karaokeOnly = SongTag(section: .none, isKaraoke: true)

        var timedUntagged = KaraokeCueLine(startMs: 500_000, endMs: 503_000, text: "sora ni hibiku", heard: "空に響く")
        timedUntagged.isTimed = true

        let lines = [
            // Untagged dialogue -> must be ignored
            KaraokeCueLine(startMs: 1_000, endMs: 3_000, text: "Good morning", heard: "おはよう"),
            // Karaoke-only WITHOUT OP/ED -> must be ignored
            KaraokeCueLine(startMs: 20_000, endMs: 23_000, text: "kaze no uta", heard: "風の歌", tag: karaokeOnly),
            // OP + Karaoke Romaji with Stage 1.5 Japanese STT -> MUST keep Romaji, NEVER substitute JP STT!
            KaraokeCueLine(startMs: 90_000, endMs: 93_000, text: "sora ni hibiku", heard: "空に響く", heardRomaji: "wrong romaji", tag: opKara),
            KaraokeCueLine(startMs: 90_050, endMs: 93_000, text: "Echoes in the sky", heard: "空に響く", tag: opTrans),
            KaraokeCueLine(startMs: 93_500, endMs: 96_500, text: "kimi no koe ga", heard: "君の声が", tag: opKara),
            KaraokeCueLine(startMs: 93_500, endMs: 96_500, text: "Your voice rings out", tag: opTrans),
            // OP-only translation WITHOUT Karaoke tag in another stretch -> must NOT form a song block
            KaraokeCueLine(startMs: 300_000, endMs: 303_000, text: "Standalone OP translation", heard: "単独の翻訳", tag: opTrans),
            // Timed-only untagged -> must NOT form a song block
            timedUntagged,
            // ED + Karaoke with stacked Romaji + Japanese cues -> Romaji wins, paired ED translation kept separately
            KaraokeCueLine(startMs: 1_300_000, endMs: 1_303_000, text: "yoru no umi e", heard: "夜の海へ", tag: edKara),
            KaraokeCueLine(startMs: 1_300_000, endMs: 1_303_000, text: "夜の海へ", heard: "夜の海へ", tag: edKara),
            KaraokeCueLine(startMs: 1_300_050, endMs: 1_303_000, text: "Toward the night sea", tag: edTrans),
        ]

        let blocks = KaraokeCueImport.blocks(in: lines)
        #expect(blocks.map(\.title) == ["Opening", "Ending"])
        #expect(blocks.map(\.section) == [.op, .ed])
        #expect(blocks.allSatisfy { $0.lane == .romaji })
        #expect(blocks[0].lyrics == "sora ni hibiku\nkimi no koe ga")
        #expect(blocks[0].translations == "Echoes in the sky\nYour voice rings out")
        #expect(!blocks[0].lyrics.contains("空に響く") && !blocks[0].lyrics.contains("君の声"))
        #expect(blocks[0].startMs == 90_000 && blocks[0].endMs == 96_500)
        // Paired translation cues are NOT included in row.cues for \k writeback
        #expect(blocks[0].rows[0].cues == [lines[2].id])
        #expect(blocks[1].lyrics == "yoru no umi e")
        #expect(blocks[1].translations == "Toward the night sea")
        #expect(blocks[1].rows[0].cues == [lines[8].id, lines[9].id])
    }

    // MARK: - C. Karaoke Stage Aspect-Coupled Resizing & Persistence

    @Test("KaraokeStageSolver aspect-coupled resizing maintains exact aspect ratio, clamps to bounds, and persists cleanly")
    func karaokeStageResizeAndPersistence() throws {
        let aspect = 16.0 / 9.0
        let solver = KaraokeStageSolver(
            aspectRatio: aspect,
            maxVideoHeight: KaraokeStageSolver.defaultVideoHeight,
            emptyHeight: 240,
            minToolsWidth: 272,
            spacing: 12
        )

        // Dragging bottom height divider down grows height & width in aspect lockstep
        let grown = solver.resizedHeight(moving: .height, by: 96, in: 1_200)
        #expect(grown > KaraokeStageSolver.defaultVideoHeight && grown <= KaraokeStageSolver.maxVideoHeight)
        #expect(grown.truncatingRemainder(dividingBy: 4) == 0)

        let grownLayout = KaraokeStageSolver(
            aspectRatio: aspect, maxVideoHeight: grown, emptyHeight: grown, minToolsWidth: 272, spacing: 12
        ).layout(width: 1_200)
        #expect(abs(grownLayout.video.width / aspect - grownLayout.video.height) <= 0.5, "Zero letterboxing/pillarboxing")
        #expect(grownLayout.isSideBySide && grownLayout.videoDivider.width == 12)
        #expect(grownLayout.tools.maxX == 1_200 && grownLayout.tools.height == grownLayout.video.height)

        // Dragging side divider left shrinks width & coupled height cleanly
        let shrunk = solver.resizedHeight(moving: .side, by: -160, in: 1_200)
        #expect(shrunk < KaraokeStageSolver.defaultVideoHeight && shrunk >= KaraokeStageSolver.minVideoHeight)

        // Extreme drag clamps cleanly to [minVideoHeight, maxVideoHeight]
        #expect(solver.resizedHeight(moving: .height, by: -10_000, in: 1_200) == KaraokeStageSolver.minVideoHeight)
        #expect(solver.resizedHeight(moving: .height, by: 10_000, in: 1_920) == KaraokeStageSolver.maxVideoHeight)
        #expect(KaraokeStageSolver.clampedVideoHeight(.nan) == KaraokeStageSolver.defaultVideoHeight)

        // Persistence round-trip via UserDefaults (never Models.swift)
        let suiteName = "mlos.qa3.stage.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(KaraokeStageSolver.loadVideoHeight(from: defaults) == KaraokeStageSolver.defaultVideoHeight)
        KaraokeStageSolver.saveVideoHeight(372, to: defaults)
        #expect(KaraokeStageSolver.loadVideoHeight(from: defaults) == 372)
        KaraokeStageSolver.saveVideoHeight(9_999, to: defaults)
        #expect(KaraokeStageSolver.loadVideoHeight(from: defaults) == KaraokeStageSolver.maxVideoHeight)
    }
}
