import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20n-QA4 • Stage 1.5 Per-Cue Slicing, Qwen3 HF Removal, Karaoke Pipeline Readiness & True Syllable Alignment")
struct LiveQA4KitTests {
    // MARK: - A. Stage 1.5 Per-Cue Slicing, OP/ED Music Isolation & Zero Duplication

    @Test("Per-cue planner pads ±200 ms clamped to neighbor midpoints, never merges consecutive cues, and chunks only > 26 s single cues")
    func perCueWindowPlanning() throws {
        let cues = [
            // Cue #011: [107_482, 109_500], Cue #012: [109_600, 111_800] (100 ms gap -> midpoint at 109_550!)
            WorkerSubtitleCueSpan(cueID: "cue-011", startMs: 107_482, endMs: 109_500),
            WorkerSubtitleCueSpan(cueID: "cue-012", startMs: 109_600, endMs: 111_800),
            // Overlapping cue #013: [111_700, 113_000] -> right of #012 clamps at 111_800, left of #013 clamps at 111_700
            WorkerSubtitleCueSpan(cueID: "cue-013", startMs: 111_700, endMs: 113_000),
            // Single 32 s monologue cue -> splits cleanly into 2 chunks sharing the same cueID
            WorkerSubtitleCueSpan(cueID: "cue-long", startMs: 130_000, endMs: 162_000),
        ]

        let windows = Stage15SubtitleWindowPlanner.buildPerCueWindows(from: cues, mediaDurationMs: 200_000)
        #expect(windows.count == 5)
        #expect(windows[0].cueID == "cue-011" && windows[0].startMs == 107_282 && windows[0].endMs == 109_550)
        #expect(windows[1].cueID == "cue-012" && windows[1].startMs == 109_550 && windows[1].endMs == 111_800)
        #expect(windows[2].cueID == "cue-013" && windows[2].startMs == 111_700 && windows[2].endMs == 113_200)
        #expect(windows[3].cueID == "cue-long" && windows[3].durationMs == 26_000)
        #expect(windows[4].cueID == "cue-long" && windows[4].durationMs <= 26_000)
        #expect(windows.allSatisfy { $0.cueSpans.count == 1 })
    }

    @Test("Per-cue cueID segments attach strictly 1:1 and multi-cue windows never duplicate one blob onto consecutive cues")
    func strictOneToOneAttachmentAndNoBlobDuplication() {
        let cues = [
            WorkerSubtitleCueSpan(cueID: "cue-011", startMs: 107_482, endMs: 109_500),
            WorkerSubtitleCueSpan(cueID: "cue-012", startMs: 109_600, endMs: 111_800),
        ]

        // 1. Strict 1:1 cueID attachment (Qwen3-ASR MLX per-cue path)
        let perCueSegments = [
            CachedSTTSegment(
                startMs: 107_282, endMs: 109_550, language: "jpn",
                text: "十一番目のセリフ", romanized: "juuichibanme no serifu",
                windowIndex: 0, cueID: "cue-011"
            ),
            CachedSTTSegment(
                startMs: 109_550, endMs: 112_000, language: "jpn",
                text: "十二番目のセリフ", romanized: "juunibanme no serifu",
                windowIndex: 1, cueID: "cue-012"
            ),
        ]
        let perCueAligned = Stage15SubtitleWindowAligner.align(cues: cues, segments: perCueSegments, mediaDurationMs: 200_000)
        #expect(perCueAligned["cue-011"]?.original == "十一番目のセリフ")
        #expect(perCueAligned["cue-012"]?.original == "十二番目のセリフ")
        #expect(perCueAligned["cue-011"]?.original != perCueAligned["cue-012"]?.original)

        // 2. Multi-cue window with word timestamps splits words cleanly across cues
        let wordSpanningSeg = CachedSTTSegment(
            startMs: 107_500, endMs: 111_700, language: "jpn",
            text: "最初の言葉次の言葉",
            words: [
                STTWordTimestamp(word: "最初の", startMs: 107_600, endMs: 108_400),
                STTWordTimestamp(word: "言葉", startMs: 108_400, endMs: 109_300),
                STTWordTimestamp(word: "次の", startMs: 109_800, endMs: 110_600),
                STTWordTimestamp(word: "言葉", startMs: 110_600, endMs: 111_500),
            ],
            windowIndex: 0
        )
        let wordAligned = Stage15SubtitleWindowAligner.align(cues: cues, segments: [wordSpanningSeg], mediaDurationMs: 200_000)
        #expect(wordAligned["cue-011"]?.original == "最初の言葉")
        #expect(wordAligned["cue-012"]?.original == "次の言葉")

        // 3. Coarse un-timestamped segment spanning two cues NEVER duplicates onto both cues
        let coarseBlob = CachedSTTSegment(
            startMs: 107_200, endMs: 112_000, language: "jpn",
            text: "二十六秒の巨大な塊",
            windowIndex: 0
        )
        let coarseAligned = Stage15SubtitleWindowAligner.align(cues: cues, segments: [coarseBlob], mediaDurationMs: 200_000)
        let populatedCount = [coarseAligned["cue-011"], coarseAligned["cue-012"]].compactMap(\.self).count
        #expect(populatedCount == 1, "A coarse un-timestamped segment must never be duplicated onto consecutive cues")
    }

    @Test("OP/ED music cues never merge with nearby dialogue cues in timestamped subtitle windows")
    func opedMusicIsolationInMergedWindows() {
        let cues = [
            WorkerSubtitleCueSpan(cueID: "dlg-before", startMs: 88_000, endMs: 89_800, isMusic: false),
            WorkerSubtitleCueSpan(cueID: "op-1", startMs: 90_000, endMs: 93_000, isMusic: true),
            WorkerSubtitleCueSpan(cueID: "op-2", startMs: 93_300, endMs: 96_000, isMusic: true),
            WorkerSubtitleCueSpan(cueID: "dlg-after", startMs: 96_200, endMs: 98_000, isMusic: false),
        ]
        let windows = Stage15SubtitleWindowPlanner.buildWindows(from: cues, mediaDurationMs: 200_000)
        #expect(windows.count == 3)
        #expect(windows[0].cueIDs == ["dlg-before"])
        #expect(windows[1].cueIDs == ["op-1", "op-2"])
        #expect(windows[2].cueIDs == ["dlg-after"])
        // Pads clamp cleanly at dialogue <-> music boundary midpoints (89_900 and 96_100)
        #expect(windows[0].endMs <= 89_900 && windows[1].startMs >= 89_900)
        #expect(windows[1].endMs <= 96_100 && windows[2].startMs >= 96_100)
    }

    @Test("AudioTrackExtractor.slicePCM16Wave preserves exact PCM16 mono sample values and offsets")
    func wavSliceSampleAccuracy() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "mlos-qa4-wav-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fullWAV = dir.appending(path: "episode.wav")
        let sampleRate = 16_000
        let totalSamples = sampleRate * 4 // 4 s
        var pcm = Data(capacity: totalSamples * 2)
        // Encode sample index mod 30_000 as PCM16 value so any byte-stride or offset shift fails loudly!
        for i in 0..<totalSamples {
            let v = Int16(i % 30_000)
            pcm.append(UInt8(truncatingIfNeeded: v & 0xFF))
            pcm.append(UInt8(truncatingIfNeeded: (v >> 8) & 0xFF))
        }
        var wav = Data()
        func le16(_ v: UInt16) { wav.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
        func le32(_ v: UInt32) { wav.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
        wav.append(contentsOf: "RIFF".utf8); le32(UInt32(36 + pcm.count))
        wav.append(contentsOf: "WAVE".utf8); wav.append(contentsOf: "fmt ".utf8)
        le32(16); le16(1); le16(1); le32(UInt32(sampleRate)); le32(UInt32(sampleRate * 2)); le16(2); le16(16)
        wav.append(contentsOf: "data".utf8); le32(UInt32(pcm.count)); wav.append(pcm)
        try wav.write(to: fullWAV)

        let sliceURL = dir.appending(path: "slice.wav")
        let bounds = try #require(try AudioTrackExtractor.slicePCM16Wave(from: fullWAV, startMs: 1_250, endMs: 2_750, to: sliceURL))
        #expect(bounds.actualStartMs == 1_250 && bounds.actualEndMs == 2_750)

        let slicedData = try Data(contentsOf: sliceURL)
        #expect(slicedData.count == 44 + Int(Double(sampleRate) * 1.5) * 2)
        // Verify first sample in slice equals exact sample #20_000 (1.25 s * 16_000 Hz)
        let firstSample = Int16(bitPattern: UInt16(slicedData[44]) | (UInt16(slicedData[45]) << 8))
        #expect(firstSample == Int16(20_000 % 30_000))
    }

    // MARK: - B. Non-MLX Qwen3 HF Model Removal & Preference Migration

    @Test("jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf is absent from catalog and saved preferences migrate automatically to MLX")
    func retiredQwen3HFRemovalAndMigration() throws {
        let removedID = "jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"
        #expect(!LocalModelSpec.catalog.contains { $0.repoID.caseInsensitiveCompare(removedID) == .orderedSame })
        #expect(!Stage15STTEngine.mlxWhisper.recommendedModels.contains { $0.caseInsensitiveCompare(removedID) == .orderedSame })
        #expect(LocalModelSpec.audioCatalog.contains { $0.repoID == ASRModelCapabilities.qwen3ASRMLXRepoID })

        #expect(ASRModelCapabilities.canonicalModelID(removedID, engine: .mlxWhisper) == ASRModelCapabilities.qwen3ASRMLXRepoID)
        #expect(ASRModelCapabilities.canonicalModelID("  JAYKWOK/qwen3-asr-1.7b-ja-anime-galgame-hf  ", engine: .mlxWhisper) == ASRModelCapabilities.qwen3ASRMLXRepoID)
        #expect(ASRModelCapabilities.canonicalModelID(removedID, engine: .remoteLAN) == removedID)

        let savedJSON = Data(#"{"stage15Engine":"mlxWhisper","stage15Model":"jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"}"#.utf8)
        var decoded = try JSONDecoder().decode(EngineConfiguration.self, from: savedJSON)
        #expect(decoded.stage15Model == ASRModelCapabilities.qwen3ASRMLXRepoID)
        #expect(decoded.takeModelMigrationNotice() == "\(removedID) → \(ASRModelCapabilities.qwen3ASRMLXRepoID)")

        let caps = ASRModelCapabilities.resolve(forModelID: decoded.stage15Model, engine: .mlxWhisper)
        #expect(caps.preferredBackend == .qwen3ASRMLX && caps.requiresPerCueSlicing && !caps.requiresTrustRemoteCode)
    }

    // MARK: - C. Karaoke Pipeline Readiness & Dependencies Step Subcategories

    @Test("KaraokePipelineConfiguration.readiness flags every missing chosen model and clears once verified")
    func karaokePipelineReadinessChecksEveryStep() {
        var pipeline = KaraokePipelineConfiguration()
        pipeline.vocalIsolation = .kimVocal2
        pipeline.dereverb = .bsRoformer
        pipeline.aligner = .mmsKaraokeJapanese

        func makeStatuses(verifiedRepos: Set<String>) -> [LocalModelStatus] {
            LocalModelSpec.catalog.map { spec in
                LocalModelStatus(
                    spec: spec,
                    directoryURL: URL(filePath: "/tmp/\(spec.directoryName)"),
                    presence: verifiedRepos.contains(spec.repoID) ? .verified : .notDownloaded,
                    sizeBytes: verifiedRepos.contains(spec.repoID) ? 1_000_000 : 0,
                    fileCount: verifiedRepos.contains(spec.repoID) ? 2 : 0
                )
            }
        }

        // All 3 chosen models missing -> 3 missing model warnings with clear impacts & scroll targets
        let allMissing = pipeline.readiness(
            statuses: makeStatuses(verifiedRepos: []),
            hasWorkerVenv: true,
            installedExtras: [.audio],
            hasFFmpeg: true
        )
        #expect(!allMissing.isReady)
        #expect(allMissing.missingModels.count == 3)
        #expect(!allMissing.vocalIsolation.isReady && !allMissing.dereverb.isReady && !allMissing.aligner.isReady)
        #expect(allMissing.blockingErrorDescription?.contains("MMS-300M") == true)
        #expect(allMissing.missingModels.map(\.stepTitle) == [
            KaraokeModelStep.vocalSeparation.title,
            KaraokeModelStep.dereverb.title,
            KaraokeModelStep.forcedAlignment.title,
        ])

        // All 3 chosen models downloaded & verified -> completely ready!
        let allVerified = pipeline.readiness(
            statuses: makeStatuses(verifiedRepos: [
                KaraokeVocalIsolationModel.kimVocal2.rawValue,
                KaraokeDereverbModel.bsRoformer.rawValue,
                KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            ]),
            hasWorkerVenv: true,
            installedExtras: [.audio],
            hasFFmpeg: true
        )
        #expect(allVerified.isReady && allVerified.missingItems.isEmpty && allVerified.blockingErrorDescription == nil)
    }

    @Test("Dependencies Karaoke Models group cleanly into ordered pipeline-step subcategories (Steps 1, 2, 3, 4)")
    func karaokeModelStepSubcategories() throws {
        let statuses = LocalModelSpec.catalog.map { spec in
            LocalModelStatus(
                spec: spec,
                directoryURL: URL(filePath: "/tmp/\(spec.directoryName)"),
                presence: .notDownloaded,
                sizeBytes: 0,
                fileCount: 0
            )
        }
        let sections = LocalModelSections(statuses, budgetGB: 64.0)
        let karaokeGroup = try #require(sections.groups.first { $0.role == .karaokeAndVocalAudio })
        let subgroups = karaokeGroup.karaokeSubgroups

        #expect(subgroups.map(\.step) == [.vocalSeparation, .dereverb, .forcedAlignment, .timingRefinement])
        #expect(subgroups[0].step.title == "Step 1 — Vocal Separation")
        #expect(subgroups[1].step.title == "Step 2 — De-Reverb / Stem Cleanup")
        #expect(subgroups[2].step.title == "Step 3 — Forced Alignment & Syllable Timing")

        // Every single Karaoke model appears in exactly one step subgroup (5 + 1 + 2 + 1 = 9 models)
        #expect(subgroups[3].models.count == 1)
        #expect(subgroups[0].models.count == 5)
        #expect(subgroups[1].models.count == 1)
        #expect(subgroups[2].models.count == 2)
        #expect(subgroups[1].models.first?.spec.repoID == KaraokeDereverbModel.bsRoformer.rawValue)
        #expect(Set(subgroups[2].models.map(\.spec.repoID)) == [
            KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            KaraokeAlignerModel.qwen3.rawValue,
        ])
        #expect(subgroups.flatMap(\.models).count == karaokeGroup.models.count)
    }

    // MARK: - D. Auto Karaoke Forced Syllable Alignment & Variable Timing Preservation

    @Test("KaraokeAlignerModel routes Japanese Romaji, kana, and kanji to MMS-300M Karaoke and non-Japanese to Qwen3")
    func alignerModelRoutingForRomaji() {
        #expect(KaraokeAlignerModel.recommended(for: "sora ni hibiku", language: nil) == .mmsKaraokeJapanese)
        #expect(KaraokeAlignerModel.recommended(for: "kumo wo tatakeba", language: "auto") == .mmsKaraokeJapanese)
        #expect(KaraokeAlignerModel.recommended(for: "君の声が響く", language: nil) == .mmsKaraokeJapanese)
        #expect(KaraokeAlignerModel.recommended(for: "きみのこえ", language: nil) == .mmsKaraokeJapanese)
        #expect(KaraokeAlignerModel.recommended(for: "hello world", language: "en") == .qwen3)
        #expect(KaraokeAlignerModel.recommended(for: "hello world", language: nil) == .qwen3)
    }

    @Test("WorkerAlignKaraokeSyllablesResult rejects silent uniform fallback and preserves variable held-vs-rapid timings in ASS and effects")
    func nonUniformSyllableTimingsPreservedThroughASSAndEffects() throws {
        // 1. Rejects uniform-fallback warning and all-zero confidence instead of faking alignment
        let uniformFallback = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "so", startSeconds: 10.0, endSeconds: 10.5, confidence: 0.0),
                .init(index: 1, text: "ra", startSeconds: 10.5, endSeconds: 11.0, confidence: 0.0),
            ],
            warnings: ["Audio slice was too short for all target characters; distributed syllable timing uniformly."]
        )
        #expect(throws: KaraokeSyllableAlignmentError.self) {
            _ = try uniformFallback.timing(of: 2, startMs: 10_000, endMs: 11_000)
        }

        let allZeroConfidence = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.qwen3.rawValue,
            syllables: [
                .init(index: 0, text: "so", startSeconds: 10.0, endSeconds: 10.5, confidence: 0.0),
                .init(index: 1, text: "ra", startSeconds: 10.5, endSeconds: 11.0, confidence: 0.0),
            ]
        )
        #expect(throws: KaraokeSyllableAlignmentError.self) {
            _ = try allZeroConfidence.timing(of: 2, startMs: 10_000, endMs: 11_000)
        }

        // 2. Genuine variable timings: rapid cluster (12 cs, 14 cs) + held note (118 cs) + rest + fast finish (16 cs)
        let aligned = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "so", startSeconds: 10.20, endSeconds: 10.32, confidence: 0.94),
                .init(index: 1, text: "ra", startSeconds: 10.32, endSeconds: 10.46, confidence: 0.91),
                .init(index: 2, text: "ni", startSeconds: 10.46, endSeconds: 11.64, confidence: 0.96),
                .init(index: 3, text: "to", startSeconds: 11.64, endSeconds: 11.80, confidence: 0.92),
            ]
        )
        let timing = try aligned.timing(of: 4, startMs: 10_000, endMs: 12_000)
        #expect(timing.leadCs == 20)
        #expect(timing.durations == [12, 14, 118, 16])
        #expect(Set(timing.durations).count == 4, "Must preserve distinct variable durations, never constant rate")

        // 3. Emit ASS script with plain \kf and with Bouncing Guide + Sung FX presets — timings stay exact!
        let line = KaraokeLine(
            index: 0,
            startMs: 10_200,
            endMs: 11_800,
            text: "sora ni to",
            japanese: "sora ni to",
            romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 12),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 14),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 118, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 16, spaceBefore: true),
            ],
            timingSource: .aligned
        )
        let doc = KaraokeDocument(lines: [line])

        var plainConfig = KaraokeRenderConfig()
        plainConfig.tagStyle = .kf
        plainConfig.showJapanese = false
        let plainScript = KaraokeEngine.script(doc, config: plainConfig)
        #expect(plainScript.contains("{\\kf12}so{\\kf14}ra {\\kf118}ni {\\kf16}to"))

        // With Bouncing Ball Guide + Sung FX: hop and sung events must land at 10.20, 10.32, 10.46, 11.64 s (NOT constant 40 cs!)
        var fxConfig = plainConfig
        fxConfig.animation.fillEffect = .bouncingBallGuide
        fxConfig.animation.sungFX = [KaraokeSungFX(.fistBarrage)]
        let fxScript = KaraokeEngine.script(doc, config: fxConfig)
        #expect(fxScript.contains("0:00:10.46") && fxScript.contains("0:00:11.64"), "Effects must fire at true syllable boundaries")
        #expect(!fxScript.contains("{\\kf40}so{\\kf40}ra"), "Preset/FX must never recalculate constant rate")

        // Transferring back to Sub Review cue preserves exact variable durations
        let cueKara = try #require(
            KaraokeCueImport.karaoke(
                for: "sora ni to",
                startMs: 10_000,
                endMs: 12_000,
                from: line,
                tagStyle: .kf,
                style: KaraokeStyle()
            )
        )
        #expect(cueKara.leadCs == 20)
        #expect(cueKara.syllables.map(\.durationCs) == [12, 14, 118, 16])
    }
}
