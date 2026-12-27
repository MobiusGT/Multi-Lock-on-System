import AppKit
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("20n-QA4 • Stage 1.5 Per-Cue Attach, Qwen3 Migration, Karaoke Pipeline Warnings, Dependencies Steps & Forced Alignment", .serialized, .onScreen)
struct LiveQA4Tests {
    // MARK: - A. Stage 1.5 Per-Cue 1:1 Attach & Zero Duplication

    @Test("AppModel.attachStage15 attaches per-cue cueID segments 1:1 and never duplicates a merged blob onto consecutive cues")
    func attachStage15PerCueIsolation() throws {
        let studio = try Studio(), model = studio.model, job = studio.job
        defer { studio.close() }
        let times = [(107_482, 109_500), (109_600, 111_800), (112_000, 114_000), (114_200, 116_000)]
        for (cue, span) in zip(studio.cues, times) {
            (cue.startMs, cue.endMs) = span
            (cue.sttOriginal, cue.sttRomanized) = ("", "")
        }
        job.durationSeconds = 200
        try studio.container.mainContext.save()

        let segments = [
            CachedSTTSegment(
                startMs: 107_282, endMs: 109_550, language: "jpn",
                text: "セリフ十一", romanized: "serifu juuichi",
                windowIndex: 0, cueID: studio.cues[0].uid.uuidString
            ),
            CachedSTTSegment(
                startMs: 109_550, endMs: 111_900, language: "jpn",
                text: "セリフ十二", romanized: "serifu juuni",
                windowIndex: 1, cueID: studio.cues[1].uid.uuidString
            ),
        ]

        model.attachStage15(segments, to: job)
        #expect(studio.cues[0].sttOriginal == "セリフ十一" && studio.cues[0].sttRomanized == "serifu juuichi")
        #expect(studio.cues[1].sttOriginal == "セリフ十二" && studio.cues[1].sttRomanized == "serifu juuni")
        #expect(studio.cues[2].sttOriginal.isEmpty)
        #expect(studio.cues[3].sttOriginal.isEmpty)
    }

    // MARK: - B. Non-MLX Qwen3 HF Model Removal & Settings Migration

    @Test("Saved jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf config migrates to MLX and is absent from local catalogs")
    func qwen3HFMigrationInApp() throws {
        let legacyID = "jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"
        let json = Data(#"{"stage15Engine":"mlxWhisper","stage15Model":"jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"}"#.utf8)
        let config = try JSONDecoder().decode(EngineConfiguration.self, from: json)
        #expect(config.stage15Model == ASRModelCapabilities.qwen3ASRMLXRepoID)

        let studio = try Studio()
        defer { studio.close() }
        #expect(!studio.model.modelCache.allModelSpecs.contains { $0.repoID.caseInsensitiveCompare(legacyID) == .orderedSame })
        #expect(studio.model.modelCache.spec(forRepoID: ASRModelCapabilities.qwen3ASRMLXRepoID) != nil)
    }

    // MARK: - C. Karaoke Pipeline Missing-Model Warnings & Dependencies Step Subcategories

    @Test("Settings → Karaoke Pipeline displays missing-model warning banner, badges, Download action, and jumps to Dependencies → Karaoke Models")
    func karaokePipelineMissingModelWarnings() async throws {
        let page = try Page(lines: 1, mode: .detailed)
        defer { page.close() }
        let model = page.model
        let emptyCache = FileManager.default.temporaryDirectory
            .appending(path: "mls-qa4-empty-models-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: emptyCache, withIntermediateDirectories: true)
        model.modelCache.setCustomRootDirectory(emptyCache)
        defer {
            model.modelCache.setCustomRootDirectory(nil)
            try? FileManager.default.removeItem(at: emptyCache)
        }
        model.modelCache.refresh()
        model.subReviewTools.pipeline.update("Test Pipeline") {
            $0.vocalIsolation = .kimVocal2
            $0.dereverb = .bsRoformer
            $0.aligner = .mmsKaraokeJapanese
        }

        page.show(Form { KaraokePipelineCard() }.formStyle(.grouped), size: CGSize(width: 720, height: 760))
        try await page.wait("Missing Karaoke Pipeline warning banner") {
            !page.buttons("Open Karaoke Models").isEmpty && !page.buttons("Download").isEmpty
        }

        #expect(!page.buttons("Open Karaoke Models").isEmpty)
        #expect(page.buttons("Download").count >= 3, "Each missing chosen Karaoke model offers a direct Download button")
        try await page.press("Open Karaoke Models") {
            model.settingsTab == .dependencies && model.settingsScrollTarget != nil
        }
        #expect(model.settingsTab == .dependencies)
    }

    @Test("Settings → Dependencies keeps Local Model Cache at top and groups Karaoke Models into Steps 1, 2, and 3")
    func dependenciesKaraokeSubcategories() async throws {
        let page = try Page(lines: 1, mode: .detailed)
        defer { page.close() }
        let cache = page.model.modelCache
        let emptyCache = FileManager.default.temporaryDirectory
            .appending(path: "mls-qa4-deps-models-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: emptyCache, withIntermediateDirectories: true)
        cache.setCustomRootDirectory(emptyCache)
        defer {
            cache.setCustomRootDirectory(nil)
            try? FileManager.default.removeItem(at: emptyCache)
        }
        cache.refresh()

        page.show(Form { DependenciesSettings() }.formStyle(.grouped), size: CGSize(width: 700, height: 9_000))
        try await page.wait("All 3 Karaoke pipeline-step subcategories rendered") {
            page.frame(describedAs: "Local Model Cache") != nil
                && page.frame(describedAs: "Step 1 — Vocal Separation") != nil
                && page.frame(describedAs: "Step 2 — De-Reverb / Stem Cleanup") != nil
                && page.frame(describedAs: "Step 3 — Forced Alignment & Syllable Timing") != nil
        }
        let cacheFrame = try #require(page.frame(describedAs: "Local Model Cache"))
        let step1Frame = try #require(page.frame(describedAs: "Step 1 — Vocal Separation"))
        let step2Frame = try #require(page.frame(describedAs: "Step 2 — De-Reverb / Stem Cleanup"))
        let step3Frame = try #require(page.frame(describedAs: "Step 3 — Forced Alignment & Syllable Timing"))
        #expect(cacheFrame.minY < step1Frame.minY)
        #expect(step1Frame.minY < step2Frame.minY)
        #expect(step2Frame.minY < step3Frame.minY)
    }

    // MARK: - D. Auto Karaoke Missing-Aligner Warning & True Variable Syllable Timings

    @Test("Auto-Time Syllables refuses silent uniform fallback when aligner is missing and preserves non-uniform timings across presets and Write Timings to Cues")
    func autoKaraokeLoudMissingErrorAndNonUniformPreservation() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }

        let emptyModels = studio.folder.appending(path: "empty-models", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: emptyModels, withIntermediateDirectories: true)
        model.modelCache.setCustomRootDirectory(emptyModels)
        defer { model.modelCache.setCustomRootDirectory(nil) }
        model.modelCache.refresh()

        // Seed an OP/ED + Karaoke Romaji cue and import it into Karaoke
        let cue = studio.cues[0]
        cue.karaokeRaw = ""
        (cue.startMs, cue.endMs, cue.editedText, cue.song) = (10_000, 12_000, "sora ni to", SongTag(section: .op, isKaraoke: true))
        for other in studio.cues.dropFirst() { other.song = SongTag(); other.karaokeRaw = "" }
        try studio.container.mainContext.save()

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        let opBlock = try #require(model.karaokeCues.blocks.first)
        studio.step { model.importKaraokeCues(opBlock, undoManager: undo) }

        // Start with uniform estimated document
        let initialLine = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 12_000, text: "sora ni to", japanese: "sora ni to", romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 50),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 50),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 50, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 50, spaceBefore: true),
            ],
            timingSource: .estimated
        )
        model.applyKaraokeDocument(KaraokeDocument(lines: [initialLine]), mediaPath: nil)

        // 1. Missing forced aligner -> surfaces loud error on BOTH karaokeErrorMessage and subReviewTools.failure, never fakes .aligned
        studio.step { model.autoTimeKaraokeLines(undoManager: undo) }
        #expect(model.karaokeErrorMessage?.contains("MMS-300M") == true)
        #expect(model.subReviewTools.failure?.detail.contains("MMS-300M") == true)
        #expect(model.karaokeDocument?.lines[0].timingSource == .estimated)

        // 2. With a real WAV and mock forced-aligner returning genuine non-uniform per-syllable spans
        let wavURL = model.stageCache.stage15AudioURL(for: studio.job.uid)
        try writeSilentWav(at: wavURL, durationSeconds: 15)
        try AudioTrackExtractor.sourceID(videoPath: studio.job.sourcePath, track: 0)
            .write(to: wavURL.deletingLastPathComponent().appending(path: "audio.source"), atomically: true, encoding: .utf8)

        let scriptURL = studio.folder.appending(path: "mock_aligner.py")
        let py = """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            if req.get("command") == "align_karaoke_syllables":
                spans = [
                    {"index": 0, "text": "so", "startSeconds": 10.20, "endSeconds": 10.32, "confidence": 0.95},
                    {"index": 1, "text": "ra", "startSeconds": 10.32, "endSeconds": 10.46, "confidence": 0.92},
                    {"index": 2, "text": "ni", "startSeconds": 10.46, "endSeconds": 11.64, "confidence": 0.97},
                    {"index": 3, "text": "to", "startSeconds": 11.64, "endSeconds": 11.80, "confidence": 0.93},
                ]
                out = {
                    "protocolVersion": 1, "requestID": req["requestID"], "kind": "result",
                    "command": "align_karaoke_syllables",
                    "karaokeSyllablesResult": {"model": "mock-mms", "syllables": spans, "warnings": [], "selectedSource": "raw"}
                }
                print(json.dumps(out), flush=True)
        """
        try py.write(to: scriptURL, atomically: true, encoding: .utf8)
        let launch = WorkerLaunchConfiguration(
            executablePath: "/usr/bin/python3",
            arguments: [scriptURL.path],
            workingDirectory: studio.folder
        )

        studio.step { model.autoTimeKaraokeLines(launchOverride: launch, undoManager: undo) }
        for _ in 0..<400 where model.subReviewTools.activity != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }

        let alignedLine = try #require(model.karaokeDocument?.lines.first)
        #expect(alignedLine.timingSource == .aligned)
        // 20n-QA5 (S-161): Linked lines preserve their cue's exact bounds and carry leading silence in `leadCs`.
        #expect(alignedLine.startMs == 10_000 && alignedLine.endMs == 12_000 && alignedLine.effectiveLeadCs == 20)
        #expect(alignedLine.syllables.map(\.durationCs) == [12, 14, 118, 16])

        // 3. Applying a curated preset/animation preserves exact non-uniform durations untouched
        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.animation.fillEffect == .bouncingBallGuide })
        let beforeChoice = model.karaokeAnimationChoice
        var nextChoice = beforeChoice
        nextChoice.use(preset)
        model.karaokeAnimationChoice = nextChoice
        studio.step { model.keepKaraokeAnimation(from: beforeChoice, undoManager: undo) }
        #expect(model.karaokeDocument?.lines.first?.syllables.map(\.durationCs) == [12, 14, 118, 16])

        // 4. Write Timings to Cues transfers exact non-uniform timings back into Sub Review cue (1 ⌘Z step)
        var result = CueToolResult()
        studio.step { result = model.writeKaraokeTimingsToCues(undoManager: undo) }
        #expect(result.changed == 1)
        #expect(cue.karaoke?.leadCs == 20)
        #expect(cue.karaoke?.syllables.map(\.durationCs) == [12, 14, 118, 16])
    }

    private func writeSilentWav(at url: URL, durationSeconds: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sampleRate: UInt32 = 16_000
        let pcm = Data(count: Int(sampleRate) * durationSeconds * 2)
        var wav = Data()
        func le16(_ v: UInt16) { wav.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
        func le32(_ v: UInt32) { wav.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
        wav.append(contentsOf: "RIFF".utf8); le32(UInt32(36 + pcm.count))
        wav.append(contentsOf: "WAVE".utf8); wav.append(contentsOf: "fmt ".utf8)
        le32(16); le16(1); le16(1); le32(sampleRate); le32(sampleRate * 2); le16(2); le16(16)
        wav.append(contentsOf: "data".utf8); le32(UInt32(pcm.count)); wav.append(pcm)
        try wav.write(to: url, options: .atomic)
    }
}
