import AppKit
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("20n-QA5 (S-161) • Karaoke Cue Links on Relaunch, Fixed Bounds, Fit Line to Vocals, Raw-Mix Fallback & Weak-Alignment Rejection", .serialized, .onScreen)
struct LiveQA5Tests {
    // MARK: - Helpers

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
        try wav.write(to: url)
    }

    private func createVerifiedModelStub(repoID: String, under root: URL) throws {
        let spec = try #require(LocalModelSpec.catalog.first { $0.repoID.caseInsensitiveCompare(repoID) == .orderedSame })
        let dir = root.appending(path: spec.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"model_type\":\"mock\"}".utf8).write(to: dir.appending(path: "config.json"))
        // Write a non-empty safetensors stub with valid header size so ModelCacheScanner verifies it.
        var st = Data()
        let header = Data("{}".utf8)
        var headerLen = UInt64(header.count).littleEndian
        withUnsafeBytes(of: &headerLen) { st.append(contentsOf: $0) }
        st.append(header)
        st.append(Data(count: 1024))
        try st.write(to: dir.appending(path: "model.safetensors"))
    }

    private func seedOPSong(in studio: Studio, lines: [(start: Int, end: Int, text: String)]) throws -> [SubtitleCue] {
        for cue in studio.cues {
            studio.container.mainContext.delete(cue)
        }
        var created: [SubtitleCue] = []
        for (idx, item) in lines.enumerated() {
            let cue = SubtitleCue(
                jobUID: studio.job.uid,
                index: idx + 1,
                startMs: item.start,
                endMs: item.end,
                zoneRaw: ZoneKind.bottom.rawValue,
                engineAText: item.text,
                engineBText: "",
                editedText: item.text
            )
            cue.song = SongTag(section: .op, isKaraoke: true)
            studio.container.mainContext.insert(cue)
            created.append(cue)
        }
        try studio.container.mainContext.save()
        return created
    }

    // MARK: - 1. Relaunch with Deleted Row, Edited Row, Repeated Chorus, Live Cue Edits & Old State File

    @Test("Relaunch preserves cue links with a deleted row, lightly edited row, repeated chorus, and picks up later Sub Review timing edits")
    func relaunchDeletedEditedChorusAndLiveCueTimes() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }

        let cues = try seedOPSong(in: studio, lines: [
            (10_000, 13_000, "asayake no sora ni"),
            (14_000, 17_000, "todoke kono uta yo"),
            (18_000, 21_000, "kimi no moto made"),
            (22_000, 25_000, "kaze o kitte hashiru"),
            (26_000, 29_000, "todoke kono uta yo"),
            (30_000, 33_000, "kimi no moto made"),
        ])

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        let opBlock = try #require(model.karaokeCues.blocks.first)
        studio.step { model.importKaraokeCues(opBlock, undoManager: undo) }

        // User deletes row 0 ("asayake no sora ni") and lightly edits row 1 ("todoke kono uta yo!").
        model.karaokeLyricsText = """
        todoke kono uta yo!
        kimi no moto made
        kaze o kitte hashiru
        todoke kono uta yo
        kimi no moto made
        """
        let saved = model.currentKaraokeState()
        #expect(saved.cueLinks?.count == 6)

        // Persist and reload from disk to simulate app relaunch (clear jobUID first so clearing text never overwrites disk).
        try model.zgmfxStore.saveKaraokeState(saved, jobUID: studio.job.uid)
        model.karaokeJobUID = nil
        model.resetKaraokeCues(for: nil)
        model.karaokeLyricsText = ""
        model.karaokeJobUID = studio.job.uid
        let reloaded = try #require(model.zgmfxStore.loadKaraokeState(jobUID: studio.job.uid))
        model.applyKaraokeState(reloaded)
        await model.readKaraokeCues()

        // Edit cue #4 ("todoke kono uta yo" chorus 2) in Sub Review AFTER relaunch.
        cues[4].startMs = 26_250
        cues[4].endMs = 29_400
        try studio.container.mainContext.save()

        let (inputs, rows) = model.linkedKaraokeLyrics()
        #expect(inputs.count == 5 && rows.count == 5)
        #expect(inputs.map(\.startMs) == [14_000, 18_000, 22_000, 26_250, 30_000])
        #expect(inputs.map(\.endMs) == [17_000, 21_000, 25_000, 29_400, 33_000])
        #expect(rows[0]?.cues == [cues[1].uid] && rows[3]?.cues == [cues[4].uid])

        // Also verify relaunch from an OLD saved state file (no cueLinks field at all) with 1 row deleted.
        var legacyState = saved
        legacyState.cueLinks = nil
        try model.zgmfxStore.saveKaraokeState(legacyState, jobUID: studio.job.uid)
        model.karaokeJobUID = nil
        model.resetKaraokeCues(for: nil)
        model.karaokeLyricsText = ""
        model.karaokeJobUID = studio.job.uid
        let legacyReloaded = try #require(model.zgmfxStore.loadKaraokeState(jobUID: studio.job.uid))
        #expect(legacyReloaded.cueLinks == nil)
        model.applyKaraokeState(legacyReloaded)
        await model.readKaraokeCues()

        let (legacyInputs, legacyRows) = model.linkedKaraokeLyrics()
        #expect(legacyInputs.count == 5 && legacyRows.count == 5)
        #expect(legacyInputs.map(\.startMs) == [14_000, 18_000, 22_000, 26_250, 30_000])
    }

    // MARK: - 2. Linked Bounds Fixed, Lead/Tail Preserved, Fit Line to Vocals (Undo + Lock)

    @Test("Linked lines keep exact cue bounds during alignment, carry lead and tail through export and write-back, and Fit Line to Vocals is undoable and respects locks")
    func linkedBoundsLeadTailAndFitLineToVocals() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }

        let cues = try seedOPSong(in: studio, lines: [
            (10_000, 14_000, "sora ni to"),
        ])
        let wavURL = model.stageCache.stage15AudioURL(for: studio.job.uid)
        try writeSilentWav(at: wavURL, durationSeconds: 20)
        try AudioTrackExtractor.sourceID(videoPath: studio.job.sourcePath, track: 0)
            .write(to: wavURL.deletingLastPathComponent().appending(path: "audio.source"), atomically: true, encoding: .utf8)

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        let opBlock = try #require(model.karaokeCues.blocks.first)
        studio.step { model.importKaraokeCues(opBlock, undoManager: undo) }
        undo.removeAllActions()

        // Seed initial synthesized line matching the cue [10_000, 14_000].
        let initial = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 14_000, text: "sora ni to", japanese: "sora ni to", romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 100),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 100),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 100, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 100, spaceBefore: true),
            ],
            timingSource: .provided
        )
        model.applyKaraokeDocument(KaraokeDocument(lines: [initial]), mediaPath: nil)

        // Mock aligner: vocals start at 10.50 s (50 cs lead) and end at 12.10 s (190 cs tail silence).
        let scriptURL = studio.folder.appending(path: "mock_align_lead_tail.py")
        try """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            if req.get("command") == "align_karaoke_syllables":
                spans = [
                    {"index": 0, "text": "so", "startSeconds": 10.50, "endSeconds": 10.62, "confidence": 0.94},
                    {"index": 1, "text": "ra", "startSeconds": 10.62, "endSeconds": 10.76, "confidence": 0.92},
                    {"index": 2, "text": "ni", "startSeconds": 10.76, "endSeconds": 11.94, "confidence": 0.96},
                    {"index": 3, "text": "to", "startSeconds": 11.94, "endSeconds": 12.10, "confidence": 0.91},
                ]
                print(json.dumps({
                    "protocolVersion": 1, "requestID": req["requestID"], "kind": "result",
                    "command": "align_karaoke_syllables",
                    "karaokeSyllablesResult": {"model": "mock-mms", "syllables": spans, "warnings": [], "selectedSource": "raw"}
                }), flush=True)
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        let launch = WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: [scriptURL.path], workingDirectory: studio.folder)

        studio.step { model.autoTimeKaraokeLines(launchOverride: launch, undoManager: undo) }
        for _ in 0..<400 where model.subReviewTools.activity != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }

        // 1. Linked line keeps EXACT cue bounds [10_000, 14_000] and stores 50 cs lead + [12, 14, 118, 16].
        let aligned = try #require(model.karaokeDocument?.lines.first)
        #expect(aligned.timingSource == .aligned)
        #expect(aligned.startMs == 10_000 && aligned.endMs == 14_000)
        #expect(aligned.leadCs == 50)
        #expect(aligned.syllables.map(\.durationCs) == [12, 14, 118, 16])

        // 2. Preview loop script & standalone ASS export carry exact bounds, lead, and tail.
        let loop = try #require(KaraokeSongLoop(document: model.karaokeDocument, selected: 0, config: model.karaokeRenderInputConfig()))
        let previewScript = loop.script()
        #expect(previewScript.contains("0:00:10.00,0:00:14.00") && previewScript.contains("{\\k50}{\\k12}so{\\k14}ra {\\k118}ni {\\k16}to"))

        // 3. Write Timings to Cues preserves leadCs = 50 and variable durations with tail intact.
        var writeResult = CueToolResult()
        studio.step { writeResult = model.writeKaraokeTimingsToCues(undoManager: undo) }
        #expect(writeResult.changed == 1)
        #expect(cues[0].startMs == 10_000 && cues[0].endMs == 14_000)
        #expect(cues[0].karaoke?.leadCs == 50 && cues[0].karaoke?.syllables.map(\.durationCs) == [12, 14, 118, 16])

        // 4. Locked timing refuses Fit Line to Vocals without changing line or cue.
        cues[0].cueLocks = .startTime
        try studio.container.mainContext.save()
        undo.removeAllActions()
        let lockedFit = model.fitKaraokeLineToVocals(0, undoManager: undo)
        #expect(!lockedFit)
        #expect(model.karaokeLine(withIndex: 0)?.startMs == 10_000 && model.karaokeLine(withIndex: 0)?.endMs == 14_000)
        #expect(cues[0].startMs == 10_000 && cues[0].endMs == 14_000)
        #expect(!undo.canUndo)

        // 5. Unlock timing -> Fit Line to Vocals moves BOTH line and cue to [10_500, 12_100] in ONE ⌘Z step.
        cues[0].cueLocks = []
        try studio.container.mainContext.save()
        let didFit = model.fitKaraokeLineToVocals(0, undoManager: undo)
        #expect(didFit)
        let fitted = try #require(model.karaokeLine(withIndex: 0))
        #expect(fitted.startMs == 10_500 && fitted.endMs == 12_100 && fitted.leadCs == nil)
        #expect(cues[0].startMs == 10_500 && cues[0].endMs == 12_100)
        #expect(cues[0].karaoke?.leadCs == 0, "Existing CueKaraoke stays locked to audio timestamps when cue start trims")
        #expect(undo.undoActionName == "Fit Line to Vocals")

        // Single undo restores both line and cue together.
        undo.undo()
        let restored = try #require(model.karaokeLine(withIndex: 0))
        #expect(restored.startMs == 10_000 && restored.endMs == 14_000 && restored.leadCs == 50)
        #expect(cues[0].startMs == 10_000 && cues[0].endMs == 14_000 && cues[0].karaoke?.leadCs == 50)
    }

    // MARK: - 3. Missing Separator Falls Back to Raw Mix & Missing Aligner Offers Installed Alternative

    @Test("Missing separator aligns on the raw mix with a warning naming the model; missing aligner offers installed alternative without switching silently")
    func missingSeparatorFallbackAndAlternativeAlignerOffer() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }

        let customCache = studio.folder.appending(path: "models-qa5", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: customCache, withIntermediateDirectories: true)
        try createVerifiedModelStub(repoID: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue, under: customCache)
        model.modelCache.setCustomRootDirectory(customCache)
        defer { model.modelCache.setCustomRootDirectory(nil) }
        model.modelCache.refresh()

        let cues = try seedOPSong(in: studio, lines: [(10_000, 12_000, "sora ni to")])
        let wavURL = model.stageCache.stage15AudioURL(for: studio.job.uid)
        try writeSilentWav(at: wavURL, durationSeconds: 15)
        try AudioTrackExtractor.sourceID(videoPath: studio.job.sourcePath, track: 0)
            .write(to: wavURL.deletingLastPathComponent().appending(path: "audio.source"), atomically: true, encoding: .utf8)

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        studio.step { model.importKaraokeCues(model.karaokeCues.blocks[0], undoManager: undo) }

        // Select a separator that is NOT downloaded on disk (`mobiusNT/karaoke-bs-roformer-mlx`).
        model.subReviewTools.pipeline.update("Test") {
            $0.vocalIsolation = .leadAndBacking
            $0.aligner = .mmsKaraokeJapanese
        }
        let initial = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 12_000, text: "sora ni to", romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 50),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 50),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 50, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 50, spaceBefore: true),
            ],
            timingSource: .estimated
        )
        model.applyKaraokeDocument(KaraokeDocument(lines: [initial]), mediaPath: nil)

        // Capture the actual JSON request sent to the worker.
        let capturedReqURL = studio.folder.appending(path: "captured_req.json")
        let scriptURL = studio.folder.appending(path: "mock_raw_fallback.py")
        try """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            if req.get("command") == "align_karaoke_syllables":
                with open(\(String(reflecting: capturedReqURL.path)), "w") as fh:
                    json.dump(req["alignKaraokeSyllables"], fh)
                spans = [
                    {"index": 0, "text": "so", "startSeconds": 10.10, "endSeconds": 10.30, "confidence": 0.90},
                    {"index": 1, "text": "ra", "startSeconds": 10.30, "endSeconds": 10.55, "confidence": 0.91},
                    {"index": 2, "text": "ni", "startSeconds": 10.55, "endSeconds": 11.40, "confidence": 0.93},
                    {"index": 3, "text": "to", "startSeconds": 11.40, "endSeconds": 11.80, "confidence": 0.89},
                ]
                print(json.dumps({
                    "protocolVersion": 1, "requestID": req["requestID"], "kind": "result",
                    "command": "align_karaoke_syllables",
                    "karaokeSyllablesResult": {"model": "mock-mms", "syllables": spans, "warnings": [], "selectedSource": "raw"}
                }), flush=True)
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        let launch = WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: [scriptURL.path], workingDirectory: studio.folder)

        // Ensure worker runtime check passes by only testing model readiness (or if venv absent in isolated test, check readiness directly).
        let modelReadiness = model.karaokePipeline.readiness(
            statuses: model.modelCache.statuses,
            hasWorkerVenv: true, installedExtras: [.audio], hasFFmpeg: true
        )
        #expect(modelReadiness.canAlign && modelReadiness.fallsBackToRawMix)
        #expect(modelReadiness.rawMixFallbackWarning?.contains("mobiusNT/karaoke-bs-roformer-mlx") == true)

        if model.workerSync.hasVirtualEnvironment && model.workerSync.installedExtras.contains(.audio) {
            studio.step { model.autoTimeKaraokeLines(launchOverride: launch, enforceReadiness: true, undoManager: undo) }
            for _ in 0..<400 where model.subReviewTools.activity != nil {
                try? await Task.sleep(for: .milliseconds(10))
            }
            let sent = try JSONDecoder().decode(WorkerAlignKaraokeSyllablesPayload.self, from: Data(contentsOf: capturedReqURL))
            #expect(sent.vocalIsolationModel == nil && sent.dereverbModel == nil, "Must downgrade to raw mix when separator is missing")
            #expect(model.karaokeDocument?.lines[0].timingSource == .aligned)
            #expect(model.karaokeDocument?.lines[0].startMs == cues[0].startMs && model.karaokeDocument?.lines[0].endMs == cues[0].endMs)
            #expect(model.karaokeWarnings.contains { $0.contains("mobiusNT/karaoke-bs-roformer-mlx") })
        }

        // Now remove MMS-300M and install Qwen3-ForcedAligner instead: chosen aligner stays MMS (no silent switch),
        // and readiness explicitly offers Qwen3.
        let altCache = studio.folder.appending(path: "models-qa5-alt", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: altCache, withIntermediateDirectories: true)
        try createVerifiedModelStub(repoID: KaraokeAlignerModel.qwen3.rawValue, under: altCache)
        model.modelCache.setCustomRootDirectory(altCache)
        model.modelCache.refresh()

        let altReadiness = model.karaokePipeline.readiness(
            statuses: model.modelCache.statuses,
            hasWorkerVenv: true, installedExtras: [.audio], hasFFmpeg: true
        )
        #expect(!altReadiness.canAlign)
        #expect(altReadiness.availableAlternativeAligners == [.qwen3])
        #expect(altReadiness.blockingErrorDescription?.contains(KaraokeAlignerModel.qwen3.title) == true)
        #expect(model.karaokePipeline.aligner == .mmsKaraokeJapanese, "Never switch aligner silently")

        // Explicit user switch is undoable.
        studio.step { model.switchKaraokeAligner(to: .qwen3, undoManager: undo) }
        #expect(model.karaokePipeline.aligner == .qwen3)
        undo.undo()
        #expect(model.karaokePipeline.aligner == .mmsKaraokeJapanese)
    }

    // MARK: - 4. Weak Alignment Rejection Keeps Cue Bounds, Spaces Evenly, Marks Estimated & Warns

    @Test("Low-confidence line is rejected, keeps cue bounds, spaces evenly as Estimated, and is named in warnings while good lines stay Aligned")
    func lowConfidenceRejectedLine() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }

        _ = try seedOPSong(in: studio, lines: [
            (10_000, 12_000, "kaze ga fuku"),
            (13_000, 15_000, "sora ni to"),
        ])
        let wavURL = model.stageCache.stage15AudioURL(for: studio.job.uid)
        try writeSilentWav(at: wavURL, durationSeconds: 20)
        try AudioTrackExtractor.sourceID(videoPath: studio.job.sourcePath, track: 0)
            .write(to: wavURL.deletingLastPathComponent().appending(path: "audio.source"), atomically: true, encoding: .utf8)

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        studio.step { model.importKaraokeCues(model.karaokeCues.blocks[0], undoManager: undo) }

        let line0 = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 12_000, text: "kaze ga fuku", romaji: "kaze ga fuku",
            syllables: [
                KaraokeSyllable(text: "ka", romaji: "ka", durationCs: 20),
                KaraokeSyllable(text: "ze", romaji: "ze", durationCs: 20),
                KaraokeSyllable(text: "ga", romaji: "ga", durationCs: 20, spaceBefore: true),
                KaraokeSyllable(text: "fu", romaji: "fu", durationCs: 20, spaceBefore: true),
                KaraokeSyllable(text: "ku", romaji: "ku", durationCs: 20),
            ],
            timingSource: .estimated
        )
        let line1 = KaraokeLine(
            index: 1, startMs: 13_000, endMs: 15_000, text: "sora ni to", romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 50),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 50),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 50, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 50, spaceBefore: true),
            ],
            timingSource: .provided
        )
        model.applyKaraokeDocument(KaraokeDocument(lines: [line0, line1]), mediaPath: nil)

        // Line 0 returns weak confidence (0.10); Line 1 returns solid confidence (0.94).
        let scriptURL = studio.folder.appending(path: "mock_weak_and_strong.py")
        try """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            if req.get("command") == "align_karaoke_syllables":
                for p in req["alignKaraokeSyllables"]["lines"]:
                    if p["startMs"] < 12500:
                        spans = [
                            {"index": 0, "text": "ka", "startSeconds": 10.10, "endSeconds": 10.30, "confidence": 0.10},
                            {"index": 1, "text": "ze", "startSeconds": 10.30, "endSeconds": 10.50, "confidence": 0.08},
                            {"index": 2, "text": "ga", "startSeconds": 10.50, "endSeconds": 10.70, "confidence": 0.12},
                            {"index": 3, "text": "fu", "startSeconds": 10.70, "endSeconds": 10.90, "confidence": 0.09},
                            {"index": 4, "text": "ku", "startSeconds": 10.90, "endSeconds": 11.10, "confidence": 0.11},
                        ]
                    else:
                        spans = [
                            {"index": 0, "text": "so", "startSeconds": 13.20, "endSeconds": 13.35, "confidence": 0.94},
                            {"index": 1, "text": "ra", "startSeconds": 13.35, "endSeconds": 13.55, "confidence": 0.93},
                            {"index": 2, "text": "ni", "startSeconds": 13.55, "endSeconds": 14.50, "confidence": 0.96},
                            {"index": 3, "text": "to", "startSeconds": 14.50, "endSeconds": 14.70, "confidence": 0.92},
                        ]
                    print(json.dumps({
                        "protocolVersion": 1, "requestID": req["requestID"], "kind": "progress",
                        "command": "align_karaoke_syllables",
                        "karaokeSyllablesResult": {"id": p["id"], "model": "mock-mms", "syllables": spans, "warnings": [], "selectedSource": "raw"}
                    }), flush=True)
                print(json.dumps({"protocolVersion": 1, "requestID": req["requestID"], "kind": "result",
                                  "command": req["command"], "karaokeSyllablesResult": {"model": "mock-mms", "syllables": []}}), flush=True)
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        let launch = WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: [scriptURL.path], workingDirectory: studio.folder)

        studio.step { model.autoTimeKaraokeLines(launchOverride: launch, undoManager: undo) }
        for _ in 0..<400 where model.subReviewTools.activity != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }

        let lines = try #require(model.karaokeDocument?.lines)
        // Line 0 rejected: keeps cue bounds [10_000, 12_000], spaced evenly (40 cs x 5 = 200 cs), Estimated, named in warnings.
        #expect(lines[0].startMs == 10_000 && lines[0].endMs == 12_000 && lines[0].leadCs == nil)
        #expect(lines[0].timingSource == .estimated)
        #expect(lines[0].syllables.map(\.durationCs) == [40, 40, 40, 40, 40])
        #expect(model.karaokeWarnings.contains { $0.contains("Line 1") && $0.contains("kaze ga fuku") })

        // Line 1 accepted: keeps cue bounds [13_000, 15_000], leadCs = 20, variable durations [15, 20, 95, 50], Aligned.
        #expect(lines[1].startMs == 13_000 && lines[1].endMs == 15_000 && lines[1].leadCs == 20)
        #expect(lines[1].timingSource == .aligned)
        #expect(lines[1].syllables.map(\.durationCs) == [15, 20, 95, 50])
    }

    // MARK: - 5. Fit Line to Vocals Button Rendered in KaraokePage UI

    @Test("KaraokePage shows Fit Line to Vocals for a linked line with lead/tail and moves the line on click")
    func karaokePageFitLineToVocalsButton() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }

        let cue = page.cues[0]
        cue.startMs = 10_000
        cue.endMs = 14_000
        cue.editedText = "sora ni to"
        cue.song = SongTag(section: .op, isKaraoke: true)
        try page.container.mainContext.save()

        model.karaokeJobUID = cue.jobUID
        await model.readKaraokeCues()
        model.importKaraokeCues(try #require(model.karaokeCues.blocks.first), undoManager: nil)
        let line = KaraokeLine(
            index: 0, startMs: 10_000, endMs: 14_000, text: "sora ni to", romaji: "sora ni to",
            syllables: [
                KaraokeSyllable(text: "so", romaji: "so", durationCs: 20),
                KaraokeSyllable(text: "ra", romaji: "ra", durationCs: 30),
                KaraokeSyllable(text: "ni", romaji: "ni", durationCs: 50, spaceBefore: true),
                KaraokeSyllable(text: "to", romaji: "to", durationCs: 40, spaceBefore: true),
            ],
            timingSource: .aligned,
            leadCs: 50
        )
        model.applyKaraokeDocument(KaraokeDocument(lines: [line]), mediaPath: nil)

        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 1_400))
        try await page.selectKaraoke(.lines)
        try await page.wait("Fit Line to Vocals button") { !page.buttons("Fit Line to Vocals").isEmpty }
        try await page.press("Fit Line to Vocals") {
            model.karaokeLine(withIndex: 0)?.startMs == 10_500 && model.karaokeLine(withIndex: 0)?.endMs == 11_900
        }
        #expect(cue.startMs == 10_500 && cue.endMs == 11_900)
    }

    // MARK: - 6. End-to-End Synthesis Keeps Linked Cue Bounds & Splits Mixed Romaji/English

    @Test("alignAndSynthesizeKaraoke preserves linked cue bounds and splits mixed Romaji/English word by word before forced alignment")
    func synthesisPreservesLinkedBoundsAndSplitsMixedLine() async throws {
        let studio = try Studio(), model = studio.model, undo = studio.undo
        defer { studio.close() }

        let mixed = "Kokoro no GATE OPEN On tsunaide JUMP."
        _ = try seedOPSong(in: studio, lines: [(10_000, 14_000, mixed)])
        let wavURL = model.stageCache.stage15AudioURL(for: studio.job.uid)
        try writeSilentWav(at: wavURL, durationSeconds: 20)
        try AudioTrackExtractor.sourceID(videoPath: studio.job.sourcePath, track: 0)
            .write(to: wavURL.deletingLastPathComponent().appending(path: "audio.source"), atomically: true, encoding: .utf8)

        model.karaokeJobUID = studio.job.uid
        await model.readKaraokeCues()
        studio.step { model.importKaraokeCues(model.karaokeCues.blocks[0], undoManager: undo) }

        let capturedSylsURL = studio.folder.appending(path: "captured_synth_syls.json")
        let scriptURL = studio.folder.appending(path: "mock_synth_and_align.py")
        try """
        import json, sys
        for raw in sys.stdin:
            req = json.loads(raw)
            cmd = req.get("command")
            if cmd == "align_karaoke":
                p = req["alignKaraoke"]
                lyric = p["lyrics"][0]
                words = [
                    ("Kokoro", 3, False), (" ", 0, False), ("no", 1, True), (" ", 0, False),
                    ("GATE", 1, True), (" ", 0, False), ("OPEN", 2, True), (" ", 0, False),
                    ("On", 1, True), (" ", 0, False), ("tsunaide", 4, True), (" ", 0, False),
                    ("JUMP", 1, True), (".", 0, False),
                ]
                syls = [{"text": t, "romaji": "" if t == " " else t, "moraCount": m, "durationCs": 30 if m else 0, "spaceBefore": sp} for t, m, sp in words]
                doc = {
                    "requestedCutMode": "fullSize", "detectedCutMode": "tvSize", "resolvedCutMode": "tvSize",
                    "lyricsCoverage": "tvSize", "detectionConfidence": 0.9, "detectionReason": "TV",
                    "songStartMs": 10000, "songEndMs": 14000, "sourceLineCount": 1, "selectedLineIndices": [0],
                    "asrAnchoredLineCount": 0, "romanizationBackend": "kana", "warnings": [],
                    "lines": [{
                        "index": 0, "sourceIndex": 0, "stanza": 0,
                        "startMs": lyric["startMs"], "endMs": lyric["endMs"],
                        "text": lyric["text"], "japanese": lyric["text"], "romaji": lyric["text"],
                        "translation": "", "syllables": syls, "rubySpans": [], "timingSource": "provided"
                    }]
                }
                print(json.dumps({"protocolVersion": 1, "requestID": req["requestID"], "kind": "result", "command": cmd, "karaokeResult": doc}), flush=True)
            elif cmd == "align_karaoke_syllables":
                p = req["alignKaraokeSyllables"]
                with open(\(String(reflecting: capturedSylsURL.path)), "w") as fh:
                    json.dump(p["syllables"], fh)
                t = 10.40
                spans = []
                for idx, s in enumerate(p["syllables"]):
                    dur = 0.25 if idx == 5 else 0.15
                    spans.append({"index": idx, "text": s, "startSeconds": round(t, 4), "endSeconds": round(t + dur, 4), "confidence": 0.92})
                    t += dur
                print(json.dumps({
                    "protocolVersion": 1, "requestID": req["requestID"], "kind": "result",
                    "command": cmd, "karaokeSyllablesResult": {"model": "mock-mms", "syllables": spans, "warnings": [], "selectedSource": "raw"}
                }), flush=True)
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        let launch = WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: [scriptURL.path], workingDirectory: studio.folder)

        model.alignAndSynthesizeKaraoke(launchOverride: launch, syllableLaunchOverride: launch, enforceReadiness: false)
        for _ in 0..<400 where model.karaokeIsAligning {
            try? await Task.sleep(for: .milliseconds(10))
        }

        let sentSyllables = try JSONDecoder().decode([String].self, from: Data(contentsOf: capturedSylsURL))
        #expect(sentSyllables == ["Ko", "ko", "ro", "no", "GATE", "OPEN", "On", "tsu", "na", "i", "de", "JUMP"])

        let line = try #require(model.karaokeDocument?.lines.first)
        #expect(line.timingSource == .aligned)
        #expect(line.startMs == 10_000 && line.endMs == 14_000, "Linked cue bounds must stay exact after synthesis alignment")
        #expect(line.leadCs == 40)
        #expect(line.syllables.filter { $0.moraCount > 0 }.map(\.text) == sentSyllables)
    }
}
