import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20n-QA5 (S-161) • Karaoke Cue Links, Fixed Bounds, Lead/Tail, Pipeline Fallback & Word-by-Word Splitting")
struct LiveQA5KitTests {
    private static func hash(_ parts: [String]) -> String {
        var hasher = SHA256()
        for part in parts { hasher.update(data: Data(part.utf8)) }
        return Data(hasher.finalize()).base64EncodedString()
    }

    static func presetScriptsDump() -> (classic: [String], vertical: [String], cueExport: [String]) {
        let words = ["そ", "ら", "に", "さ", "く", "は", "な"]
        let pageLine = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 1_000 + 300 * words.count,
            text: words.joined(), romaji: "so ra ni sa ku ha na", translation: "Flowers in the sky",
            syllables: words.enumerated().map { idx, w in
                KaraokeSyllable(text: w, romaji: "la", durationCs: 30, spaceBefore: idx > 0)
            }
        )
        let doc = KaraokeDocument(lines: [pageLine])
        var classic: [String] = []
        var vertical: [String] = []
        var cueExport: [String] = []
        classic.reserveCapacity(KaraokeAnimationPreset.curated.count)
        vertical.reserveCapacity(KaraokeAnimationPreset.curated.count)
        cueExport.reserveCapacity(KaraokeAnimationPreset.curated.count)

        for preset in KaraokeAnimationPreset.curated {
            var classicCfg = KaraokeRenderConfig()
            classicCfg.layout = .classicFansub
            classicCfg.tagStyle = preset.fill ?? .kf
            classicCfg.animation = preset.animation
            classic.append(KaraokeEngine.script(doc, config: classicCfg))

            var verticalCfg = KaraokeRenderConfig()
            verticalCfg.layout = .verticalRight
            verticalCfg.tagStyle = preset.fill ?? .kf
            verticalCfg.showRomaji = false
            verticalCfg.showTranslation = false
            verticalCfg.showRuby = false
            verticalCfg.animation = preset.animation
            vertical.append(KaraokeEngine.script(doc, config: verticalCfg))

            let karaoke = CueKaraoke(
                leadCs: 30,
                syllables: ["so", "ra ", "ni ", "sa", "ku ", "ha", "na"].map { .init(text: $0, durationCs: 30) },
                tagStyle: preset.fill ?? .kf,
                style: KaraokeStyle().animated(preset.animation)
            )
            let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_400, text: karaoke.text, karaoke: karaoke)
            cueExport.append(ASSExporter.render([cue]))
        }
        return (classic, vertical, cueExport)
    }

    // MARK: - 1. Full 619-Preset Byte Parity with HEAD

    @Test("All 619 curated preset scripts match HEAD byte for byte")
    func allPresetScriptsParityWithHEAD() throws {
        let dump = Self.presetScriptsDump()
        #expect(KaraokeAnimationPreset.curated.count == 619)
        let classicHash = Self.hash(dump.classic)
        let verticalHash = Self.hash(dump.vertical)
        let cueHash = Self.hash(dump.cueExport)
        // Exact SHA-256 hashes captured at HEAD (f60876c) before any S-161 edits.
        #expect(classicHash == "2luGa7LyM/ohk8q6fqJPPiq94hNihoR2ZMlocrgxeAg=")
        #expect(verticalHash == "aPDEbJE+EZD4p3bFDwgFCvNXbFQ+Zj+U80XrovxFmXY=")
        #expect(cueHash == "ne7y3hjAxkxAEcKFo5S8hJlafnxFDkFZZLIhRrcKnC4=")
        if let outPath = ProcessInfo.processInfo.environment["MLS_PRESET_DUMP_PATH"], !outPath.isEmpty {
            let combined = zip(KaraokeAnimationPreset.curated, zip(dump.classic, zip(dump.vertical, dump.cueExport))).map { preset, scripts in
                "=== PRESET: \(preset.name) ===\n--- CLASSIC ---\n\(scripts.0)\n--- VERTICAL ---\n\(scripts.1.0)\n--- CUE ---\n\(scripts.1.1)\n"
            }.joined()
            try combined.write(toFile: outPath, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - 2. Persisted Cue Links & Old State File Decoding

    @Test("ZGMFXKaraokeState persists cueLinks cleanly and older state files without cueLinks or leadCs still decode")
    func cueLinksPersistenceAndBackwardDecode() throws {
        let cue1 = UUID(), cue2 = UUID()
        let links = [
            KaraokeCueLink(cues: [cue1], startMs: 10_000, endMs: 13_200, lyric: "asayake no sora", lane: .romaji),
            KaraokeCueLink(cues: [cue2], startMs: 13_500, endMs: 16_800, lyric: "kaze ga fuku machi", lane: .japanese),
        ]
        let lineWithLead = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 13_200,
            text: "asayake no sora", romaji: "asayake no sora",
            syllables: [KaraokeSyllable(text: "a", romaji: "a", durationCs: 40), KaraokeSyllable(text: "sa", romaji: "sa", durationCs: 50)],
            timingSource: .aligned,
            leadCs: 35
        )
        let state = ZGMFXKaraokeState(
            rawLyrics: "asayake no sora\nkaze ga fuku machi",
            songStartMs: 10_000,
            songEndMs: 16_800,
            document: KaraokeDocument(lines: [lineWithLead]),
            cueLinks: links
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(state)
        let decoded = try JSONDecoder().decode(ZGMFXKaraokeState.self, from: encoded)
        #expect(decoded == state)
        #expect(decoded.cueLinks == links)
        #expect(decoded.document?.lines.first?.leadCs == 35)

        // State without cueLinks / without leadCs omits both keys for exact legacy parity.
        let bare = ZGMFXKaraokeState(rawLyrics: "sora", songStartMs: 0, songEndMs: 5_000)
        let bareJSON = String(decoding: try encoder.encode(bare), as: UTF8.self)
        #expect(!bareJSON.contains("cueLinks"))

        // Hand-crafted legacy JSON from before S-161 (no cueLinks, no leadCs on KaraokeLine).
        let legacyJSON = """
        {
          "rawLyrics": "sora ni hibiku",
          "rawTranslation": "Echoes in the sky",
          "requestedCutMode": "auto",
          "songStartMs": 90000,
          "songEndMs": 94000,
          "renderConfig": {},
          "document": {
            "requestedCutMode": "auto",
            "detectedCutMode": "tvSize",
            "resolvedCutMode": "tvSize",
            "lyricsCoverage": "tvSize",
            "detectionConfidence": 0.9,
            "detectionReason": "TV length",
            "songStartMs": 90000,
            "songEndMs": 94000,
            "sourceLineCount": 1,
            "selectedLineIndices": [0],
            "asrAnchoredLineCount": 0,
            "romanizationBackend": "kana",
            "warnings": [],
            "lines": [{
              "index": 0,
              "sourceIndex": 0,
              "stanza": 0,
              "startMs": 90000,
              "endMs": 94000,
              "text": "sora ni hibiku",
              "japanese": "sora ni hibiku",
              "romaji": "sora ni hibiku",
              "translation": "Echoes in the sky",
              "syllables": [{"text": "so", "romaji": "so", "moraCount": 1, "durationCs": 200, "spaceBefore": false},
                            {"text": "ra", "romaji": "ra", "moraCount": 1, "durationCs": 200, "spaceBefore": false}],
              "rubySpans": [],
              "timingSource": "provided"
            }]
          }
        }
        """
        let legacyDecoded = try JSONDecoder().decode(ZGMFXKaraokeState.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.cueLinks == nil)
        #expect(legacyDecoded.document?.lines.first?.leadCs == nil)
        #expect(legacyDecoded.document?.lines.first?.effectiveLeadCs == 0)
        #expect(legacyDecoded.rawLyrics == "sora ni hibiku")
    }

    // MARK: - 3. Resilient Row-by-Row Matching (Deleted, Added, Lightly Edited, Repeated Choruses)

    private static func makeBlock(_ rows: [(start: Int, lyric: String)], section: SongSection = .op, title: String = "Opening") -> KaraokeCueBlock {
        KaraokeCueBlock(
            section: section,
            title: title,
            rows: rows.map { KaraokeCueBlock.Row(cues: [UUID()], startMs: $0.start, endMs: $0.start + 3_000, lyric: $0.lyric, lane: .romaji) }
        )
    }

    @Test("Deleting one row never unlinks the other rows, and lightly edited and added rows stay aligned in order")
    func deletedEditedAndAddedRows() {
        let block = Self.makeBlock([
            (10_000, "asayake no sora ni"),
            (14_000, "hikari ga furisosogu"),
            (18_000, "kaze o kitte hashiru"),
            (22_000, "mada minu mirai e"),
            (26_000, "tsubasa o hirogete"),
        ])

        // 1. One row deleted (4 of 5 rows): all 4 remaining rows keep their exact cue times.
        var oneDeleted = KaraokeEngine.lyricInputs(lyrics: """
            asayake no sora ni
            hikari ga furisosogu
            mada minu mirai e
            tsubasa o hirogete
            """)
        let linkedDeleted = KaraokeCueImport.link(&oneDeleted, to: block)
        #expect(linkedDeleted.count == 4)
        #expect(oneDeleted.map(\.startMs) == [10_000, 14_000, 22_000, 26_000])
        #expect(linkedDeleted[2]?.cues == block.rows[3].cues)

        // 2. Deleted row + lightly edited row + added row together.
        var mixed = KaraokeEngine.lyricInputs(lyrics: """
            asayake no sora ni
            hikari ga furisosogu!
            brand new bridge line
            mada minu mirai wo
            tsubasa o hirogete
            """)
        let linkedMixed = KaraokeCueImport.link(&mixed, to: block)
        #expect(mixed.map(\.startMs) == [10_000, 14_000, nil, 22_000, 26_000])
        #expect(linkedMixed[0]?.cues == block.rows[0].cues)
        #expect(linkedMixed[1]?.cues == block.rows[1].cues)
        #expect(linkedMixed[2] == nil)
        #expect(linkedMixed[3]?.cues == block.rows[3].cues)
        #expect(linkedMixed[4]?.cues == block.rows[4].cues)
    }

    @Test("Repeated choruses preserve their exact order even when a verse line is deleted or lightly edited")
    func repeatedChorusesOrderPreserving() {
        let block = Self.makeBlock([
            (10_000, "hoshi no furu oka de"),       // 0: Verse 1
            (14_000, "todoke kono uta yo"),         // 1: Chorus 1A
            (18_000, "kimi no moto made"),          // 2: Chorus 1B
            (24_000, "yoru o koete yuku"),          // 3: Verse 2
            (28_000, "todoke kono uta yo"),         // 4: Chorus 2A (repeat)
            (32_000, "kimi no moto made"),          // 5: Chorus 2B (repeat)
        ])

        // Delete Verse 1 (row 0) and lightly edit Chorus 1A ("todoke kono uta yo!").
        var editedChorus = KaraokeEngine.lyricInputs(lyrics: """
            todoke kono uta yo!
            kimi no moto made
            yoru o koete yuku
            todoke kono uta yo
            kimi no moto made
            """)
        let links1 = KaraokeCueImport.link(&editedChorus, to: block)
        #expect(editedChorus.map(\.startMs) == [14_000, 18_000, 24_000, 28_000, 32_000])
        #expect(links1[0]?.cues == block.rows[1].cues && links1[3]?.cues == block.rows[4].cues)

        // Delete Chorus 1 completely (rows 1-2), keep Verse 1 + Verse 2 + Chorus 2.
        var secondChorusOnly = KaraokeEngine.lyricInputs(lyrics: """
            hoshi no furu oka de
            yoru o koete yuku
            todoke kono uta yo
            kimi no moto made
            """)
        let links2 = KaraokeCueImport.link(&secondChorusOnly, to: block)
        #expect(secondChorusOnly.map(\.startMs) == [10_000, 24_000, 28_000, 32_000])
        #expect(links2[2]?.cues == block.rows[4].cues && links2[3]?.cues == block.rows[5].cues)

        // Rebuild link for an older saved state with no cueLinks picks Opening over Ending.
        let ending = Self.makeBlock([
            (1_300_000, "shizuka na umi ni"),
            (1_304_000, "tsuki ga ukabu yo"),
        ], section: .ed, title: "Ending")
        let rebuilt = KaraokeCueImport.bestMatchingBlock(
            forLyrics: "todoke kono uta yo!\nkimi no moto made\nyoru o koete yuku\ntodoke kono uta yo\nkimi no moto made",
            in: [ending, block]
        )
        #expect(rebuilt == block)
        #expect(KaraokeCueImport.bestMatchingBlock(forLyrics: "completely unrelated custom song\nnothing matches here", in: [block, ending]) == nil)
    }

    // MARK: - 4. Lead & Tail Silence Through Export and Write-Back

    @Test("KaraokeLine leadCs and tail silence survive ASS export, vertical ruby, animations, and CueKaraoke write-back; absent lead stays byte-identical")
    func leadAndTailSurviveExportAndWriteBack() throws {
        // Line inside cue [10_000, 14_000] (400 cs): 50 cs lead, 160 cs sung (12+14+118+16), 190 cs tail silence.
        let line = KaraokeLine(
            index: 0,
            startMs: 10_000,
            endMs: 14_000,
            text: "sora ni to",
            japanese: "sora ni to",
            romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 12),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 14),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 118, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 16, spaceBefore: true),
            ],
            timingSource: .aligned,
            leadCs: 50
        )
        let doc = KaraokeDocument(lines: [line])

        // 1. Plain Classic Fansub export keeps exact event bounds [10.00, 14.00], leading {\kf50}, and exact variable durations (tail preserved!).
        var plain = KaraokeRenderConfig()
        plain.tagStyle = .kf
        plain.showJapanese = false
        let plainScript = KaraokeEngine.script(doc, config: plain)
        #expect(plainScript.contains("Dialogue: 1,0:00:10.00,0:00:14.00,Karaoke-Romaji,,0,0,0,,{\\kf50}{\\kf12}so{\\kf14}ra {\\kf118}ni {\\kf16}to"))

        // 2. Animated export (Bouncing Guide + Sung FX) fires at 10.50, 10.62, 10.76, 11.94..12.10 (NOT rescaled to 14.00).
        var fx = plain
        fx.animation.fillEffect = .bouncingBallGuide
        fx.animation.sungFX = [KaraokeSungFX(.fistBarrage)]
        let fxScript = KaraokeEngine.script(doc, config: fx)
        #expect(fxScript.contains("0:00:10.50") && fxScript.contains("0:00:10.76") && fxScript.contains("0:00:11.94") && fxScript.contains("0:00:12.10"))

        // 3. Write-back to Sub Review CueKaraoke carries exact leadCs (50) and durations ([12, 14, 118, 16]) with tail untouched.
        let cueKara = try #require(
            KaraokeCueImport.karaoke(
                for: "sora ni to",
                startMs: 10_000,
                endMs: 14_000,
                from: line,
                tagStyle: .kf,
                style: KaraokeStyle()
            )
        )
        #expect(cueKara.leadCs == 50)
        #expect(cueKara.syllables.map(\.durationCs) == [12, 14, 118, 16])
        #expect(cueKara.durationCs == 210, "Leaves 190 cs of tail silence at the end of the 400 cs cue")

        // 4. Without a lead (leadCs == nil vs 0), output is byte-for-byte identical.
        let noLeadNil = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 11_600, text: "sora ni to", romaji: "sora ni to",
            syllables: line.syllables, timingSource: .aligned, leadCs: nil
        )
        let noLeadZero = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 11_600, text: "sora ni to", romaji: "sora ni to",
            syllables: line.syllables, timingSource: .aligned, leadCs: 0
        )
        #expect(noLeadZero.leadCs == nil)
        #expect(KaraokeEngine.script(KaraokeDocument(lines: [noLeadNil]), config: plain) == KaraokeEngine.script(KaraokeDocument(lines: [noLeadZero]), config: plain))
    }

    // MARK: - 5. Pipeline Readiness: Separator/De-Reverb Raw-Mix Fallback & Aligner Alternative Offer

    private static func statuses(verifiedRepos: Set<String>) -> [LocalModelStatus] {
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

    @Test("Missing vocal separator or de-reverb falls back to raw mix with a warning; missing aligner blocks and offers installed alternative without switching")
    func pipelineReadinessFallbackAndAlignerOffer() {
        // 1. Missing separator (`mobiusNT/karaoke-bs-roformer-mlx`), verified aligner -> canAlign == true, falls back to raw mix!
        var sepMissing = KaraokePipelineConfiguration()
        sepMissing.vocalIsolation = .leadAndBacking
        sepMissing.aligner = .mmsKaraokeJapanese
        let sepReadiness = sepMissing.readiness(
            statuses: Self.statuses(verifiedRepos: [KaraokeAlignerModel.mmsKaraokeJapanese.rawValue]),
            hasWorkerVenv: true, installedExtras: [.audio], hasFFmpeg: true
        )
        #expect(sepReadiness.canAlign)
        #expect(sepReadiness.fallsBackToRawMix)
        #expect(sepReadiness.blockingErrorDescription == nil)
        #expect(sepReadiness.rawMixFallbackWarning?.contains("mobiusNT/karaoke-bs-roformer-mlx") == true)
        let downgraded = sepReadiness.effectivePipeline(from: sepMissing)
        #expect(downgraded.vocalIsolation == .rawMix && downgraded.dereverb == nil && !downgraded.comparesRawAndDry)

        // 2. Verified separator + missing de-reverb -> falls back to raw mix naming the de-reverb model.
        var dereverbMissing = KaraokePipelineConfiguration()
        dereverbMissing.vocalIsolation = .kimVocal2
        dereverbMissing.dereverb = .bsRoformer
        dereverbMissing.aligner = .mmsKaraokeJapanese
        let drReadiness = dereverbMissing.readiness(
            statuses: Self.statuses(verifiedRepos: [
                KaraokeVocalIsolationModel.kimVocal2.rawValue,
                KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            ]),
            hasWorkerVenv: true, installedExtras: [.audio], hasFFmpeg: true
        )
        #expect(drReadiness.canAlign && drReadiness.fallsBackToRawMix)
        #expect(drReadiness.rawMixFallbackWarning?.contains(KaraokeDereverbModel.bsRoformer.rawValue) == true)
        #expect(drReadiness.effectivePipeline(from: dereverbMissing).vocalIsolation == .rawMix)

        // 3. Chosen aligner missing while alternative aligner IS installed -> blocked, offers alternative, never mutates pipeline.
        var alignerMissing = KaraokePipelineConfiguration()
        alignerMissing.aligner = .mmsKaraokeJapanese
        let altReadiness = alignerMissing.readiness(
            statuses: Self.statuses(verifiedRepos: [KaraokeAlignerModel.qwen3.rawValue]),
            hasWorkerVenv: true, installedExtras: [.audio], hasFFmpeg: true
        )
        #expect(!altReadiness.canAlign)
        #expect(altReadiness.availableAlternativeAligners == [.qwen3])
        #expect(altReadiness.blockingErrorDescription?.contains(KaraokeAlignerModel.qwen3.title) == true)
        #expect(alignerMissing.aligner == .mmsKaraokeJapanese)

        // 4. Missing worker runtime or FFmpeg blocks alignment even when models are downloaded.
        let noRuntime = sepMissing.readiness(
            statuses: Self.statuses(verifiedRepos: [KaraokeAlignerModel.mmsKaraokeJapanese.rawValue]),
            hasWorkerVenv: false, installedExtras: [], hasFFmpeg: true
        )
        #expect(!noRuntime.canAlign && noRuntime.blockingErrorDescription != nil)
        let noFFmpeg = sepMissing.readiness(
            statuses: Self.statuses(verifiedRepos: [KaraokeAlignerModel.mmsKaraokeJapanese.rawValue]),
            hasWorkerVenv: true, installedExtras: [.audio], hasFFmpeg: false
        )
        #expect(!noFFmpeg.canAlign && noFFmpeg.blockingErrorDescription != nil)
    }

    // MARK: - 6. Weak Alignment Rejection Thresholds

    @Test("KaraokeAlignmentQualityPolicy rejects low mean confidence and excessive zero-length syllables")
    func weakAlignmentRejection() throws {
        // Low mean confidence (0.14 < 0.25) -> rejected.
        let lowConf = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "so", startSeconds: 10.0, endSeconds: 10.4, confidence: 0.12),
                .init(index: 1, text: "ra", startSeconds: 10.4, endSeconds: 10.8, confidence: 0.16),
                .init(index: 2, text: "ni", startSeconds: 10.8, endSeconds: 11.2, confidence: 0.14),
            ]
        )
        let lowTiming = try lowConf.timing(of: 3, startMs: 10_000, endMs: 12_000)
        #expect(KaraokeAlignmentQualityPolicy.rejectionReason(for: lowConf, durations: lowTiming.durations) != nil)

        // Too many zero-length syllables (2 of 5 = 40% > 20%) -> rejected even with high confidence on the rest.
        let collapsed = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "ki", startSeconds: 10.0, endSeconds: 10.5, confidence: 0.90),
                .init(index: 1, text: "mi", startSeconds: 10.5, endSeconds: 10.5, confidence: 0.80),
                .init(index: 2, text: "no", startSeconds: 10.5, endSeconds: 11.0, confidence: 0.88),
                .init(index: 3, text: "ko", startSeconds: 11.0, endSeconds: 11.0, confidence: 0.82),
                .init(index: 4, text: "e", startSeconds: 11.0, endSeconds: 11.6, confidence: 0.91),
            ]
        )
        let collapsedTiming = try collapsed.timing(of: 5, startMs: 10_000, endMs: 12_000)
        #expect(KaraokeAlignmentQualityPolicy.rejectionReason(for: collapsed, durations: collapsedTiming.durations) != nil)

        // Solid alignment -> accepted (nil rejection reason).
        let solid = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "so", startSeconds: 10.2, endSeconds: 10.4, confidence: 0.82),
                .init(index: 1, text: "ra", startSeconds: 10.4, endSeconds: 10.7, confidence: 0.78),
                .init(index: 2, text: "ni", startSeconds: 10.7, endSeconds: 11.5, confidence: 0.91),
            ]
        )
        let solidTiming = try solid.timing(of: 3, startMs: 10_000, endMs: 12_000)
        #expect(KaraokeAlignmentQualityPolicy.rejectionReason(for: solid, durations: solidTiming.durations) == nil)
    }

    // MARK: - 7. Word-by-Word Mixed Romaji & English Splitting

    @Test("Word-by-word splitting divides Romaji words into morae and keeps English words whole")
    func mixedRomajiEnglishSplitting() {
        // Original CC0 mixed Romaji + English lines mirroring real anime OP patterns.
        let mixed1 = "Kokoro no GATE OPEN On tsunaide JUMP."
        let parts1 = KaraokeSyllabifier.split(mixed1)
        #expect(parts1 == ["Ko", "ko", "ro ", "no ", "GATE ", "OPEN ", "On ", "tsu", "na", "i", "de ", "JUMP."])
        #expect(parts1.joined() == mixed1)

        let mixed2 = "Kimi to ONE MORE TIME hashiridasu!"
        let parts2 = KaraokeSyllabifier.split(mixed2)
        #expect(parts2 == ["Ki", "mi ", "to ", "ONE ", "MORE ", "TIME ", "ha", "shi", "ri", "da", "su!"])
        #expect(parts2.joined() == mixed2)

        // Lowercase English words stay whole too, while all-caps Romaji words still split into morae.
        #expect(KaraokeSyllabifier.split("Kokoro no gate open on tsunaide jump.") == ["Ko", "ko", "ro ", "no ", "gate ", "open ", "on ", "tsu", "na", "i", "de ", "jump."])
        #expect(KaraokeSyllabifier.split("Kimi no YUME o") == ["Ki", "mi ", "no ", "YU", "ME ", "o"])

        // Pure English lines stay word-whole.
        #expect(KaraokeSyllabifier.split("You are here to see me") == ["You ", "are ", "here ", "to ", "see ", "me"])
        #expect(KaraokeSyllabifier.split("Hold me tight, don't let go") == ["Hold ", "me ", "tight, ", "don't ", "let ", "go"])

        // Pure Romaji with "you" (よう) still splits into morae.
        #expect(KaraokeSyllabifier.split("sora ni hibiku you ni") == ["so", "ra ", "ni ", "hi", "bi", "ku ", "yo", "u ", "ni"])

        // KaraokeLine.splittingRomaji applies the exact same word-by-word split.
        let line = KaraokeLine(
            index: 0, startMs: 0, endMs: 3_000,
            text: mixed1, romaji: mixed1,
            syllables: [
                KaraokeSyllable(text: "Kokoro", romaji: "Kokoro", moraCount: 3, durationCs: 60),
                KaraokeSyllable(text: " ", romaji: "", moraCount: 0),
                KaraokeSyllable(text: "no", romaji: "no", moraCount: 1, durationCs: 20, spaceBefore: true),
                KaraokeSyllable(text: " ", romaji: "", moraCount: 0),
                KaraokeSyllable(text: "GATE", romaji: "GATE", moraCount: 1, durationCs: 30, spaceBefore: true),
                KaraokeSyllable(text: " ", romaji: "", moraCount: 0),
                KaraokeSyllable(text: "OPEN", romaji: "OPEN", moraCount: 2, durationCs: 40, spaceBefore: true),
                KaraokeSyllable(text: " ", romaji: "", moraCount: 0),
                KaraokeSyllable(text: "On", romaji: "On", moraCount: 1, durationCs: 20, spaceBefore: true),
                KaraokeSyllable(text: " ", romaji: "", moraCount: 0),
                KaraokeSyllable(text: "tsunaide", romaji: "tsunaide", moraCount: 4, durationCs: 80, spaceBefore: true),
                KaraokeSyllable(text: " ", romaji: "", moraCount: 0),
                KaraokeSyllable(text: "JUMP", romaji: "JUMP", moraCount: 1, durationCs: 50, spaceBefore: true),
                KaraokeSyllable(text: ".", romaji: ".", moraCount: 0),
            ]
        )
        let splitLine = line.splittingRomaji
        let sungTexts = splitLine.syllables.filter { $0.moraCount > 0 }.map(\.text)
        #expect(sungTexts == ["Ko", "ko", "ro", "no", "GATE", "OPEN", "On", "tsu", "na", "i", "de", "JUMP"])
        #expect(splitLine.syllables.reduce(0) { $0 + $1.durationCs } == 300)
    }
}
