import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import Testing

@MainActor
@Suite("21p Auto-Time Syllables", .serialized)
struct Milestone21pAppTests {
    // Original test lyrics (CC0). Emit two good lines before an unexpected exit or a long wait.
    private func worker(_ bench: Bench, mode: String) -> WorkerLaunchConfiguration {
        let script = """
        import json, sys, time
        req = json.load(sys.stdin)
        def send(kind, **result):
            print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"],
                                  kind=kind, karaokeSyllablesResult=dict(model="mock", **result))), flush=True)
        p = req["alignKaraokeSyllables"]
        for i, line in enumerate(p.get("lines", [p])):
            if i == 2 and "\(mode)" == "stop": time.sleep(30)
            if i == 2 and "\(mode)" == "crash": sys.exit(9)
            start = line["startMs"] / 10
            spans = [dict(text="ku", startCs=start+5, endCs=start+30, confidence=0.9),
                     dict(text="mo", startCs=start+30, endCs=start+80, confidence=0.9)]
            if "\(mode)" == "weak":
                for span in spans: span["confidence"] = 0.1
            send("progress" if "lines" in p else "result", id=line.get("id"), syllables=spans)
        if "lines" in p: send("result", syllables=[])
        """
        return WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: ["-c", script], workingDirectory: bench.folder)
    }

    private func line(_ i: Int, _ source: KaraokeTimingSource) -> KaraokeLine {
        KaraokeLine(index: i, startMs: 1_000 + 2_000 * i, endMs: 2_000 + 2_000 * i, text: "kumo", romaji: "kumo",
                    syllables: [.init(text: "ku", romaji: "ku", durationCs: 40), .init(text: "mo", romaji: "mo", durationCs: 40)],
                    timingSource: source)
    }

    @Test func overwriteProtection() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        model.karaokeJobUID = bench.job.uid
        var lines = [line(0, .aligned), line(1, .estimated), line(2, .estimated), line(3, .provided), line(4, .estimated)]
        lines[0].leadCs = 7
        lines[0].syllables[0].durationCs = 13
        model.applyKaraokeDocument(.init(lines: lines), mediaPath: nil)
        let old = AppModel.karaokeTake(of: lines[1])
        var take = old
        take.karaoke.syllables[0].durationCs = 33
        take.karaoke.syllables[1].durationCs = 67
        #expect(model.setKaraokeTake(take, from: old, line: 1, name: "Tap Timing", undoManager: nil))
        model.updateKaraokeSyllableDuration(2, syllable: 0, durationCs: 29, undoManager: nil)
        let before = try #require(model.karaokeDocument)
        #expect(before.lines[1].timingSource == .manual && before.lines[2].timingSource == .manual)
        model.autoTimeKaraokeLines(launchOverride: worker(bench, mode: "weak"), undoManager: bench.undo)
        await bench.tools.finish()
        let after = try #require(model.karaokeDocument)
        #expect(after.lines.prefix(4) == before.lines.prefix(4))
        #expect(model.karaokeWarnings.count { $0.contains("kept its earlier timing") } == 4)
        #expect(after.lines[4].timingSource == .estimated && after.lines[4].syllables.map(\.durationCs) == [50, 50])
        bench.undo.undo()
        #expect(model.karaokeDocument == before && !bench.undo.canUndo)
    }

    @Test func importedTimingAndLocks() async throws {
        let bench = try Bench(["kumo", "kumo"]), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        bench.cues[0].karaoke = CueKaraoke(sourceText: #"{\k5}{\k33}ku{\k62}mo"#)
        bench.cues[1].cueLocks = .timing
        let original = bench.cues.map(\.karaokeRaw), times = bench.times
        model.autoTimeSyllables(of: bench.all, launchOverride: worker(bench, mode: "weak"), undoManager: bench.undo)
        await bench.tools.finish()
        #expect(bench.cues.map(\.karaokeRaw) == original && bench.times == times && !bench.undo.canUndo)
        #expect(bench.tools.note?.text.contains("Kept earlier timing") == true)
    }

    @Test func movedCue() {
        var original = line(0, .aligned)
        original.leadCs = 10
        var moved = original
        moved.startMs = 2_000
        moved.endMs = 2_900
        _ = AppModel.rejectedTiming(&moved, previous: original, reason: "No match")
        #expect(moved.syllables == original.syllables && moved.leadCs == 10 && moved.timingSource == .aligned)
        moved.endMs = 2_890
        _ = AppModel.rejectedTiming(&moved, previous: original, reason: "No match")
        #expect(moved.timingSource == .estimated && moved.leadCs == nil && moved.syllables.map(\.durationCs) == [45, 44])
    }

    @Test(arguments: ["stop", "crash"])
    func interrupted(mode: String) async throws {
        let bench = try Bench(["kumo", "kumo", "kumo", "kumo"]), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        bench.cues[3].cueLocks = .timing
        let bounds = bench.times
        model.autoTimeSyllables(of: bench.all, launchOverride: worker(bench, mode: mode), undoManager: bench.undo)
        if mode == "stop" {
            for _ in 0..<300 where !model.activityCenter.items.contains(where: { $0.step == "Line 2 of 3" }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            let item = try #require(model.activityCenter.items.first { $0.step == "Line 2 of 3" })
            #expect(bench.cues.allSatisfy { $0.karaoke == nil })
            model.activityCenter.stop(item.id)
        }
        await bench.tools.finish()
        #expect(bench.times == bounds)
        #expect(bench.cues.map { $0.karaoke != nil } == [true, true, false, false])
        #expect(bench.tools.note?.text.contains("1 line was not timed") == true)
        #expect(bench.undo.undoActionName == "Auto-Time Syllables")
        bench.undo.undo()
        #expect(bench.cues.allSatisfy { $0.karaoke == nil } && !bench.undo.canUndo)
    }

    @Test func cutsAndEpisodeVoice() async throws {
        let bench = try Bench(["kumo", "kumo"]), model = bench.model
        defer { bench.close() }
        let wav = model.stageCache.stage15AudioURL(for: bench.job.uid)
        try FileManager.default.createDirectory(at: wav.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 30_000)).write(to: wav)
        bench.cues[1].startMs = 22_000
        bench.cues[1].endMs = 23_000
        bench.tools.pipeline.update("Test") { $0.vocalIsolation = .kimVocal2 }
        let settings = model.karaokePipeline
        model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let cuts = try #require(bench.requests().first?.lines)
        #expect(bench.requests().count == 1 && cuts.count == 2)
        #expect(Set(cuts.compactMap(\.audioPath)).count == 2 && Set(cuts.compactMap(\.vocalCacheDir)).count == 2)
        #expect(cuts.map(\.startMs) == [1_000, 1_000])
        let folder = model.stageCache.stage15VocalIsolatedDirectory(for: bench.job.uid, create: true)
        let stem = folder.appending(path: try #require(settings.dryStemFileName))
        try FileManager.default.copyItem(at: wav, to: stem)
        let marker = AudioTrackExtractor.vocalStemSourceFingerprint(inputWavURL: wav, track: 0)
        try AudioTrackExtractor.writeVocalIsolatedDirectoryMarker(in: folder, fingerprint: marker)
        model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let episode = try #require(bench.requests().last)
        #expect(episode.audioPath == wav.path && episode.vocalCacheDir == folder.path)
        #expect(episode.lines?.map(\.startMs) == [1_000, 22_000])
        #expect(model.karaokePipeline == settings)
    }

    @Test func synthesisCrash() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        model.karaokeJobUID = bench.job.uid
        model.karaokeLyricsText = "kumo\nkumo\nkumo"
        model.karaokeSongStartMs = 0
        model.karaokeSongEndMs = 8_000
        let document = KaraokeDocument(lines: (0..<3).map { line($0, .estimated) })
        let data = try JSONEncoder().encode(document)
        let code = """
        import json, sys
        req = json.load(sys.stdin)
        print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"],
                              kind="result", karaokeResult=json.loads(sys.argv[1]))))
        """
        let launch = WorkerLaunchConfiguration(
            executablePath: "/usr/bin/python3", arguments: ["-c", code, String(decoding: data, as: UTF8.self)], workingDirectory: bench.folder
        )
        model.alignAndSynthesizeKaraoke(launchOverride: launch, syllableLaunchOverride: worker(bench, mode: "crash"), undoManager: bench.undo)
        await model.karaokeTask?.value
        let result = try #require(model.karaokeDocument)
        #expect(result.lines.map(\.timingSource) == [.aligned, .aligned, .estimated])
        #expect(model.karaokeWarnings.contains { $0.contains("1 line was not timed") })
        #expect(bench.undo.undoActionName == "Align & Synthesize")
        bench.undo.undo()
        #expect(model.karaokeDocument == nil && !bench.undo.canUndo)
    }
}
