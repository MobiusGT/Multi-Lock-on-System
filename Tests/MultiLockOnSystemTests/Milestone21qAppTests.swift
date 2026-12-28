import AppKit
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing

private func makeTestKaraokeLine(
    _ index: Int,
    startMs: Int,
    endMs: Int,
    text: String = "kumo",
    source: KaraokeTimingSource = .estimated
) -> KaraokeLine {
    let parts = KaraokeSyllabifier.split(text, splitsMorae: true)
    var syllables: [KaraokeSyllable] = []
    var nextSpace = false
    for raw in parts {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { continue }
        syllables.append(KaraokeSyllable(text: trimmed, romaji: trimmed, durationCs: 40, spaceBefore: nextSpace))
        nextSpace = raw.last?.isWhitespace == true
    }
    return KaraokeLine(
        index: index,
        sourceIndex: index,
        startMs: startMs,
        endMs: endMs,
        text: text,
        japanese: text,
        romaji: text,
        syllables: syllables,
        timingSource: source
    )
}

@MainActor
@Suite("21q Whole-song MMS, per-line retry menu & suspect jump", .serialized)
struct Milestone21qAppTests {
    // MARK: - Helpers

    private func makeLine(
        _ index: Int,
        startMs: Int,
        endMs: Int,
        text: String = "kumo",
        source: KaraokeTimingSource = .estimated
    ) -> KaraokeLine {
        makeTestKaraokeLine(index, startMs: startMs, endMs: endMs, text: text, source: source)
    }

    private func writeWav(at url: URL, durationMs: Int = 15_000) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: durationMs)).write(to: url)
    }

    /// Mock worker that logs every `align_karaoke_syllables` request and returns configurable spans/bounds.
    private func mockWorker(
        in folder: URL,
        mode: String = "good",
        derivedBounds: [(Int, Int)] = []
    ) throws -> WorkerLaunchConfiguration {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let boundsJSON = String(decoding: try JSONEncoder().encode(derivedBounds.map { [$0.0, $0.1] }), as: UTF8.self)
        let script = """
        import json, sys
        req = json.load(sys.stdin)
        with open("requests_21q.jsonl", "a") as log:
            print(json.dumps(req), file=log)
        cmd = req["command"]
        def emit(kind, **kwargs):
            print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=cmd, kind=kind, **kwargs)), flush=True)

        bounds = json.loads(sys.argv[1])
        mode = sys.argv[2]
        if cmd == "align_karaoke":
            p = req["alignKaraoke"]
            lines = []
            for idx, item in enumerate(p["lyrics"]):
                text = item["text"]
                s_ms = item.get("startMs") if item.get("startMs") is not None else (idx * 2000)
                e_ms = item.get("endMs") if item.get("endMs") is not None else (s_ms + 1500)
                words = [w for w in text.split() if w]
                syls = []
                for wi, w in enumerate(words):
                    syls.append(dict(text=w, romaji=w, moraCount=1, durationCs=50, spaceBefore=(wi > 0)))
                lines.append(dict(
                    index=idx, sourceIndex=idx, stanza=0,
                    startMs=s_ms, endMs=e_ms, text=text, japanese=text, romaji=text,
                    translation="", syllables=syls, rubySpans=[],
                    timingSource="provided" if item.get("startMs") is not None else "estimated"
                ))
            doc = dict(
                requestedCutMode=p.get("cutMode", "auto"), detectedCutMode="tvSize", resolvedCutMode="tvSize",
                lyricsCoverage="tvSize", detectionConfidence=0.9, detectionReason="TV",
                songStartMs=p.get("songStartMs", 0), songEndMs=p.get("songEndMs", 15000),
                sourceLineCount=len(lines), selectedLineIndices=list(range(len(lines))),
                asrAnchoredLineCount=0, romanizationBackend="kana", warnings=[], lines=lines
            )
            emit("result", karaokeResult=doc)
        elif cmd == "align_karaoke_syllables":
            p = req["alignKaraokeSyllables"]
            rows = p.get("lines") or [p]
            is_batch = p.get("lines") is not None
            for i, row in enumerate(rows):
                syls = row.get("syllables") or ["ku", "mo"]
                if p.get("wholeSong") and i < len(bounds):
                    s_ms, e_ms = bounds[i]
                else:
                    s_ms, e_ms = row["startMs"], row["endMs"]
                span_s = max(0.05, (e_ms - s_ms) / 1000.0)
                lead = 0.0 if p.get("wholeSong") else min(0.10, span_s * 0.1)
                usable = max(0.04, span_s - lead)
                step = usable / max(1, len(syls))
                spans = []
                for j, syl in enumerate(syls):
                    conf = 0.92
                    if mode == "weak":
                        conf = 0.10
                    elif mode == "weak_first" and i == 0:
                        conf = 0.10
                    elif mode == "low_conf":
                        conf = 0.38
                    elif mode == "outlier" and len(syls) >= 3 and j == 1:
                        conf = 0.15
                    a = s_ms / 1000.0 + lead + j * step
                    b = a + step
                    spans.append(dict(index=j, text=syl, startSeconds=round(a, 4), endSeconds=round(b, 4), confidence=conf))
                reply = dict(model=p.get("model", "mock"), syllables=spans, warnings=[], selectedSource="dry" if p.get("vocalIsolationModel") else "raw")
                if p.get("wholeSong") and i < len(bounds):
                    reply["startMs"] = s_ms
                    reply["endMs"] = e_ms
                if is_batch:
                    reply["id"] = row["id"]
                    emit("progress", karaokeSyllablesResult=reply)
                else:
                    emit("result", karaokeSyllablesResult=reply)
            if is_batch:
                emit("result", karaokeSyllablesResult=dict(model=p.get("model", "mock"), syllables=[]))
        """
        return WorkerLaunchConfiguration(
            executablePath: "/usr/bin/python3",
            arguments: ["-c", script, boundsJSON, mode],
            workingDirectory: folder
        )
    }

    private func loggedSyllableRequests(in folder: URL) -> [WorkerAlignKaraokeSyllablesPayload] {
        let logURL = folder.appending(path: "requests_21q.jsonl")
        let raw = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return raw.split(separator: "\n").compactMap { line in
            try? JSONDecoder().decode(WorkerRequest.self, from: Data(line.utf8)).alignKaraokeSyllables
        }
    }

    // MARK: - 1. Whole-Song Pass for Unlinked Lyrics vs Per-Line Path for Linked Cues

    @Test("Unlinked pasted lyrics invoke whole-song MMS pass and populate line + syllable times; linked cues stay pinned on per-line path")
    func unlinkedWholeSongVsLinkedPerLine() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let wav = model.stageCache.stage15AudioURL(for: bench.job.uid)
        try writeWav(at: wav, durationMs: 15_000)

        // Part A: Unlinked pasted lyrics (no cue links) -> wholeSong == true, derives non-overlapping bounds & syllables.
        model.karaokeJobUID = bench.job.uid
        model.karaokeLyricsText = "kumo sora\nkaze hana"
        model.setKaraokeSongSpan(startMs: 1_000, endMs: 12_000)

        let derived = [(2_400, 4_800), (6_200, 9_100)]
        let synthWorker = try mockWorker(in: bench.folder, mode: "good", derivedBounds: derived)
        model.alignAndSynthesizeKaraoke(
            launchOverride: synthWorker,
            syllableLaunchOverride: synthWorker,
            enforceReadiness: false,
            undoManager: bench.undo
        )
        await model.karaokeTask?.value

        let requests = loggedSyllableRequests(in: bench.folder)
        let wholeReq = try #require(requests.last)
        #expect(wholeReq.wholeSong == true)
        #expect(wholeReq.songStartMs == 1_000 && wholeReq.songEndMs == 12_000)
        #expect(wholeReq.lines?.count == 2)

        let doc = try #require(model.karaokeDocument)
        #expect(doc.lines.count == 2)
        #expect(doc.lines[0].startMs == 2_400 && doc.lines[0].endMs == 4_800 && doc.lines[0].timingSource == .aligned)
        #expect(doc.lines[1].startMs == 6_200 && doc.lines[1].endMs == 9_100 && doc.lines[1].timingSource == .aligned)
        #expect(doc.lines[1].startMs >= doc.lines[0].endMs)
        #expect(doc.lines[0].syllables.allSatisfy { $0.durationCs > 0 })

        // Part B: Linked cues from Sub Review -> wholeSong == nil (21p per-line path), cue bounds NEVER move.
        bench.cues[0].startMs = 2_000
        bench.cues[0].endMs = 4_500
        bench.cues[0].editedText = "kumo sora"
        bench.cues[0].song = SongTag(section: .op, isKaraoke: true)
        bench.cues[1].startMs = 5_000
        bench.cues[1].endMs = 7_500
        bench.cues[1].editedText = "kaze hana"
        bench.cues[1].song = SongTag(section: .op, isKaraoke: true)
        bench.cues[2].isNoise = true
        try bench.container.mainContext.save()

        await model.readKaraokeCues()
        let block = try #require(model.karaokeCues.blocks.first)
        model.importKaraokeCues(block, undoManager: nil)

        model.alignAndSynthesizeKaraoke(
            launchOverride: synthWorker,
            syllableLaunchOverride: synthWorker,
            enforceReadiness: false,
            undoManager: bench.undo
        )
        await model.karaokeTask?.value

        let linkedReq = try #require(loggedSyllableRequests(in: bench.folder).last)
        #expect(linkedReq.wholeSong == nil, "Linked cues must stay on the 21p per-line MMS path")
        let linkedDoc = try #require(model.karaokeDocument)
        #expect(linkedDoc.lines[0].startMs == 2_000 && linkedDoc.lines[0].endMs == 4_500)
        #expect(linkedDoc.lines[1].startMs == 5_000 && linkedDoc.lines[1].endMs == 7_500)
        #expect(linkedDoc.lines[0].timingSource == .aligned && linkedDoc.lines[1].timingSource == .aligned)
    }

    // MARK: - 2. Per-Line Retry Menu Overrides, Global Settings Preservation, Atomic Undo, Locks & Failure Safety

    @Test("Karaoke per-line retries preserve global pipeline settings, apply in one undo step, respect locks, and never overwrite good timing on failure")
    func karaokePerLineRetriesUndoLocksAndFailureSafety() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let wav = model.stageCache.stage15AudioURL(for: bench.job.uid)
        try writeWav(at: wav, durationMs: 15_000)

        // Seed 2 linked OP lines so we can test cue-bound pinning and CueLockFlags.timing.
        bench.cues[0].startMs = 2_000
        bench.cues[0].endMs = 4_000
        bench.cues[0].editedText = "ku mo"
        bench.cues[0].song = SongTag(section: .op, isKaraoke: true)
        bench.cues[1].startMs = 5_000
        bench.cues[1].endMs = 7_000
        bench.cues[1].editedText = "so ra"
        bench.cues[1].song = SongTag(section: .op, isKaraoke: true)
        bench.cues[2].isNoise = true
        try bench.container.mainContext.save()

        model.karaokeJobUID = bench.job.uid
        await model.readKaraokeCues()
        model.importKaraokeCues(try #require(model.karaokeCues.blocks.first), undoManager: nil)

        var line0 = makeLine(0, startMs: 2_000, endMs: 4_000, text: "ku mo", source: .aligned)
        line0.leadCs = 12
        line0.syllables[0].durationCs = 70
        line0.syllables[1].durationCs = 90
        let line1 = makeLine(1, startMs: 5_000, endMs: 7_000, text: "so ra", source: .estimated)
        model.applyKaraokeDocument(KaraokeDocument(lines: [line0, line1]), mediaPath: nil)

        let savedGlobal = model.karaokePipeline
        #expect(savedGlobal.aligner == .mmsKaraokeJapanese && savedGlobal.vocalIsolation == .rawMix)

        // A. Retry with Other Aligner (Qwen3) on line 1: one-off override, global stays MMS, one ⌘Z step, bounds unchanged.
        bench.undo.removeAllActions()
        let goodWorker = try mockWorker(in: bench.folder, mode: "good")
        model.retryKaraokeLines(
            [1],
            override: .init(aligner: .qwen3),
            launchOverride: goodWorker,
            undoManager: bench.undo
        )
        await bench.tools.finish()

        let qwenReq = try #require(loggedSyllableRequests(in: bench.folder).last)
        #expect(qwenReq.model == KaraokeAlignerModel.qwen3.rawValue)
        #expect(qwenReq.wholeSong == nil && qwenReq.lines == nil)
        #expect(model.karaokePipeline == savedGlobal, "Global pipeline settings must stay untouched")
        #expect(model.karaokeLine(withIndex: 1)?.timingSource == .aligned)
        #expect(model.karaokeLine(withIndex: 1)?.startMs == 5_000 && model.karaokeLine(withIndex: 1)?.endMs == 7_000)
        #expect(bench.undo.undoActionName == "Retry with Qwen3 ForcedAligner")
        bench.undo.undo()
        #expect(model.karaokeLine(withIndex: 1) == line1 && !bench.undo.canUndo)

        // B. Retry on Isolated Vocals with existing episode dry stem: reuses episode stem, global stays Raw Mix.
        let vocalDir = model.stageCache.stage15VocalIsolatedDirectory(for: bench.job.uid, create: true)
        var stemConfig = KaraokePipelineConfiguration()
        stemConfig.vocalIsolation = .kimVocal2
        let stemURL = vocalDir.appending(path: try #require(stemConfig.dryStemFileName))
        try FileManager.default.copyItem(at: wav, to: stemURL)
        let fp = AudioTrackExtractor.vocalStemSourceFingerprint(inputWavURL: wav, track: 0)
        try AudioTrackExtractor.writeVocalIsolatedDirectoryMarker(in: vocalDir, fingerprint: fp)

        model.retryKaraokeLines(
            [1],
            override: .init(isolatesVocals: true),
            launchOverride: goodWorker,
            undoManager: bench.undo
        )
        await bench.tools.finish()

        let vocalReq = try #require(loggedSyllableRequests(in: bench.folder).last)
        #expect(vocalReq.vocalIsolationModel == KaraokeVocalIsolationModel.kimVocal2.rawValue)
        #expect(vocalReq.vocalCacheDir == vocalDir.path, "Must reuse existing episode dry vocal stem")
        #expect(model.karaokePipeline == savedGlobal)

        // C. Retry on Raw Mix when global is Isolated Vocals: sends raw mix, preserves global Isolated Vocals.
        bench.tools.pipeline.update("Test") { $0.vocalIsolation = .kimVocal2 }
        let isolatedGlobal = model.karaokePipeline
        model.retryKaraokeLines(
            [1],
            override: .init(isolatesVocals: false),
            launchOverride: goodWorker,
            undoManager: bench.undo
        )
        await bench.tools.finish()
        let rawReq = try #require(loggedSyllableRequests(in: bench.folder).last)
        #expect(rawReq.vocalIsolationModel == nil && rawReq.vocalCacheDir == nil)
        #expect(model.karaokePipeline == isolatedGlobal)
        bench.tools.pipeline.update("Restore") { $0.vocalIsolation = .rawMix }

        // D. Failed retry NEVER overwrites previously aligned timing on line 0, and flags line 0 as Suspect.
        bench.undo.removeAllActions()
        let beforeWeak = try #require(model.karaokeLine(withIndex: 0))
        let weakWorker = try mockWorker(in: bench.folder, mode: "weak")
        model.retryKaraokeLines([0], launchOverride: weakWorker, undoManager: bench.undo)
        await bench.tools.finish()

        #expect(model.karaokeLine(withIndex: 0) == beforeWeak, "Failed retry must preserve earlier aligned timing")
        #expect(!bench.undo.canUndo)
        #expect(model.karaokeTimingReview.karaokeDiagnostics[0]?.isFailure == true)

        // E. Locked timing prevents retry completely (no worker call, no undo).
        bench.cues[0].cueLocks = .timing
        try bench.container.mainContext.save()
        let countBeforeLock = loggedSyllableRequests(in: bench.folder).count
        model.retryKaraokeLines([0], launchOverride: goodWorker, undoManager: bench.undo)
        await bench.tools.finish()
        #expect(loggedSyllableRequests(in: bench.folder).count == countBeforeLock)
        #expect(model.lastBatchSkippedLockedCount == 1 && !bench.undo.canUndo)
    }

    @Test("Sub Review per-line retry respects locks, global pipeline, failure safety, and atomic undo")
    func subReviewPerLineRetryAndSuspectClearing() async throws {
        let bench = try Bench(["ku mo", "so ra"]), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        bench.cues[0].song = SongTag(section: .op, isKaraoke: true)
        bench.cues[1].song = SongTag(section: .op, isKaraoke: true)
        bench.cues[1].cueLocks = .timing
        let originalBounds = bench.times
        let savedGlobal = model.karaokePipeline

        // Seed existing karaoke on cue 0 so we can verify failure protection.
        let originalKaraoke = CueKaraoke(sourceText: #"{\k5}{\k33}ku {\k62}mo"#)
        bench.cues[0].karaoke = originalKaraoke
        try bench.container.mainContext.save()

        // Weak retry on cue 0 preserves existing karaoke and flags cue 0 suspect.
        let weakWorker = try mockWorker(in: bench.folder, mode: "weak")
        model.retrySyllables(of: [bench.cues[0].uid], override: .init(aligner: .qwen3), launchOverride: weakWorker, undoManager: bench.undo)
        await bench.tools.finish()
        #expect(bench.cues[0].karaoke == originalKaraoke && bench.times == originalBounds)
        #expect(model.karaokePipeline == savedGlobal)
        #expect(model.karaokeTimingReview.cueFlags(for: bench.cues).map(\.id) == [bench.cues[0].uid])

        // Clean retry on both cues skips locked cue 1, updates cue 0 in one ⌘Z step, and clears its suspect flag.
        let goodWorker = try mockWorker(in: bench.folder, mode: "good")
        model.retrySyllables(of: bench.all, override: .init(aligner: .qwen3), launchOverride: goodWorker, undoManager: bench.undo)
        await bench.tools.finish()
        #expect(bench.times == originalBounds)
        #expect(bench.cues[0].karaoke != originalKaraoke && bench.cues[1].karaoke == nil)
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(model.karaokePipeline == savedGlobal)
        #expect(model.karaokeTimingReview.cueFlags(for: bench.cues).isEmpty)
        #expect(bench.undo.undoActionName == "Retry with Qwen3 ForcedAligner")
        bench.undo.undo()
        #expect(bench.cues[0].karaoke == originalKaraoke && !bench.undo.canUndo)
    }

    // MARK: - 3. Retry Failed Lines, Next Suspect / Previous Jump & Mark Reviewed / Clean Retry

    @Test("Retry Failed Lines re-runs only failed/suspect lines and clean retry clears them from the suspect queue")
    func retryFailedLinesOnlyAndClearsSuspectQueue() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let wav = model.stageCache.stage15AudioURL(for: bench.job.uid)
        try writeWav(at: wav, durationMs: 15_000)

        model.karaokeJobUID = bench.job.uid
        let lines = [
            makeLine(0, startMs: 1_000, endMs: 2_500, text: "ku mo", source: .estimated),
            makeLine(1, startMs: 3_000, endMs: 4_500, text: "so ra", source: .estimated),
            makeLine(2, startMs: 5_000, endMs: 6_500, text: "ki mi", source: .estimated),
        ]
        model.applyKaraokeDocument(KaraokeDocument(lines: lines), mediaPath: nil)

        // First run: line 0 fails (weak), lines 1 & 2 succeed cleanly.
        let partialWorker = try mockWorker(in: bench.folder, mode: "weak_first")
        model.autoTimeKaraokeLines(launchOverride: partialWorker, undoManager: bench.undo)
        await bench.tools.finish()

        #expect(model.karaokeTimingReview.retryableKaraokeIndices(in: model.karaokeDocument) == [0])
        #expect(model.karaokeTimingReview.karaokeFlags(for: try #require(model.karaokeDocument?.lines)).map(\.id) == [0])
        let line1Before = try #require(model.karaokeLine(withIndex: 1))

        // Click Retry Failed Lines: ONLY line 0 is sent to the worker, and clean success removes it from suspect queue.
        bench.undo.removeAllActions()
        let goodWorker = try mockWorker(in: bench.folder, mode: "good")
        model.retryFailedKaraokeLines(launchOverride: goodWorker, undoManager: bench.undo)
        await bench.tools.finish()

        let retryReq = try #require(loggedSyllableRequests(in: bench.folder).last)
        #expect(retryReq.lines == nil && retryReq.text == "ku mo", "Only failed line 0 should be retried")
        #expect(model.karaokeLine(withIndex: 0)?.timingSource == .aligned)
        #expect(model.karaokeLine(withIndex: 1) == line1Before)
        #expect(model.karaokeTimingReview.retryableKaraokeIndices(in: model.karaokeDocument).isEmpty)
        #expect(model.karaokeTimingReview.karaokeFlags(for: try #require(model.karaokeDocument?.lines)).isEmpty)
        #expect(bench.undo.undoActionName == "Retry Failed Lines")
    }
}

@MainActor
@Suite("21q Suspect jump & Retry Failed Lines UI", .serialized, .onScreen)
struct Milestone21qUIAppTests {
    @Test("Next Suspect / Previous jumps across overlapping and suspect lines, switches to .lines, and Mark Reviewed / manual edit clears flags")
    func nextSuspectJumpSwitchesSectionAndMarkReviewedClearsQueue() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }

        model.sidebar = .karaoke
        let lines = [
            makeTestKaraokeLine(0, startMs: 1_000, endMs: 3_500, text: "ku mo", source: .aligned),
            makeTestKaraokeLine(1, startMs: 3_000, endMs: 5_000, text: "so ra", source: .aligned), // overlaps line 0
            makeTestKaraokeLine(2, startMs: 5_000, endMs: 7_000, text: "ka ze", source: .aligned), // touching edge -> clean
            makeTestKaraokeLine(3, startMs: 8_000, endMs: 10_000, text: "ki mi no unmei wo", source: .aligned), // suspect outlier
        ]
        model.applyKaraokeDocument(KaraokeDocument(lines: lines), mediaPath: nil)
        model.karaokeTimingReview.setKaraokeRunDiagnostics([
            3: KaraokeLineAlignmentDiagnostic(
                reasons: [.outlierWord],
                detail: "Check lyrics or reading near “unmei” (15% confidence between strong neighbors)",
                meanConfidence: 0.72,
                outlierWordText: "unmei"
            ),
        ])

        // Start on .lyrics section and verify Next Suspect jumps straight to .lines and selects line 1 (after line 0).
        page.show(KaraokePage(), size: CGSize(width: 1_100, height: 820))
        try await page.selectKaraoke(.lyrics)
        #expect(model.karaokeSelectedLineIndex == 0)

        let jumped1 = model.jumpToSuspectKaraokeLine(by: 1)
        #expect(jumped1 == 1 && model.karaokeSelectedLineIndex == 1)
        try await page.wait("Switched to Lines section with Suspect Lines bar and Retry Failed Lines") {
            page.karaokeSection == .lines
                && !page.buttons("Next Suspect").isEmpty
                && !page.buttons("Mark Reviewed").isEmpty
                && !page.buttons("Retry Failed Lines").isEmpty
        }

        // Next Suspect -> line 3 (skipping clean touching line 2); Previous -> line 1.
        #expect(model.jumpToSuspectKaraokeLine(by: 1) == 3 && model.karaokeSelectedLineIndex == 3)
        #expect(model.jumpToSuspectKaraokeLine(by: -1) == 1 && model.karaokeSelectedLineIndex == 1)

        // Manual timing edit on line 3 clears its suspect flag.
        model.nudgeKaraokeLine(3, byMs: 50, undoManager: nil)
        #expect(model.karaokeTimingReview.karaokeFlags(for: try #require(model.karaokeDocument?.lines)).map(\.id) == [0, 1])

        // Mark Reviewed dismisses lines 0 and 1 for the session; Suspect Lines bar hides cleanly.
        model.markKaraokeLineReviewed(0)
        model.markKaraokeLineReviewed(1)
        #expect(model.karaokeTimingReview.karaokeFlags(for: try #require(model.karaokeDocument?.lines)).isEmpty)
        try await page.wait("Suspect Lines bar hidden") { page.buttons("Next Suspect").isEmpty }
    }
}
