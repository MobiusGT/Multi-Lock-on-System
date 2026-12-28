import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Lines of one second each, with their own store and without a window.
@MainActor
final class Bench {
    let container: ModelContainer
    let model: AppModel
    let undo = UndoManager()
    let job = ExtractionJob(title: "Episode 1", sourcePath: "", status: .completed)
    private(set) var cues: [SubtitleCue] = []
    let folder = FileManager.default.temporaryDirectory.appending(path: "mls-19d-\(UUID().uuidString)", directoryHint: .isDirectory)

    init(_ texts: [String] = ["ki mi", "no mo", "ko e"]) throws {
        container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: folder)
        container.mainContext.insert(job)
        for (place, text) in texts.enumerated() {
            let start = 1_000 + place * 2_000
            let cue = SubtitleCue(jobUID: job.uid, index: place + 1, startMs: start, endMs: start + 1_000, engineAText: text, engineBText: "", editedText: text)
            container.mainContext.insert(cue)
            cues.append(cue)
        }
        try container.mainContext.save()
        model.sidebar = .sttCompare
        model.selectedJobUID = job.uid
        model.selectedCueUID = cues[0].uid
        model.subReviewTools.episode = job.uid
    }

    var tools: SubReviewTools { model.subReviewTools }
    var all: Set<UUID> { Set(cues.map(\.uid)) }
    var times: [ClosedRange<Int>] { cues.map { $0.startMs...$0.endMs } }

    /// 100 ms per frame until 4 s, then 50 ms.
    func useVariableFrames() {
        let starts = (0..<40).map { Double($0) / 10 } + (0..<80).map { 4 + Double($0) / 20 }
        model.frameTimelines[job.uid] = EpisodeFrames(timeline: VideoFrameTimeline(frameStartTimes: starts, lastFrameEndTime: 8)!, state: .exact)
    }

    func writeSound() throws {
        let url = model.stageCache.stage15AudioURL(for: job.uid)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 10_000)).write(to: url)
    }

    /// A worker that finds two syllables: 50 ms after the start of the line for 300 ms, and 400 ms after it for 500 ms.
    func worker(_ kind: String = "result", before: String = "") throws -> WorkerLaunchConfiguration {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = """
        import json, sys, time
        req = json.load(sys.stdin)
        with open("requests", "a") as log:
            print(json.dumps(req), file=log)
        \(before)
        def emit(kind, **result):
            print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"],
                                  kind=kind, karaokeSyllablesResult=dict(model="m", **result))), flush=True)
        if "\(kind)" == "unknown":
            sys.exit(0)
        p = req["alignKaraokeSyllables"]
        for row in p.get("lines", [p]):
            s = row["startMs"] // 10
            spans = [dict(text="a", startCs=s+5, endCs=s+35, confidence=0.9),
                     dict(text="b", startCs=s+40, endCs=s+90, confidence=0.8)]
            emit("progress" if "lines" in p else "result", id=row.get("id"), syllables=spans)
        if "lines" in p:
            emit("result", syllables=[])
        """
        return WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: ["-c", script], workingDirectory: folder)
    }

    func requests() -> [WorkerAlignKaraokeSyllablesPayload] {
        ((try? String(contentsOf: folder.appending(path: "requests"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(WorkerRequest.self, from: Data($0.utf8)).alignKaraokeSyllables }
    }

    func close() { try? FileManager.default.removeItem(at: folder) }
}

@Suite("19d Sub Review tools", .serialized)
@MainActor
struct SubReviewToolsTests {
    // MARK: Timing

    @Test("Snap to Scene Cuts is one undo step, and a locked line stays and is counted")
    func snap() throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let before = bench.times
        #expect(model.snapToSceneCuts(bench.all, undoManager: bench.undo) == CueToolResult(), "No cuts are known")
        bench.tools.setSceneCuts(.init(path: "", times: [900, 2_150, 2_900, 5_100]), of: bench.job.uid)
        bench.cues[1].cueLocks = .startTime
        let result = model.snapToSceneCuts(bench.all, undoManager: bench.undo)
        #expect(result == CueToolResult(changed: 2, skippedLocked: 1) && model.lastBatchSkippedLockedCount == 1)
        #expect(bench.tools.note?.text == "2 lines snapped · 1 locked line skipped")
        #expect(bench.times == [900...2_150, 3_000...4_000, 5_100...6_000])
        #expect(bench.undo.undoActionName == "Snap to Scene Cuts")
        bench.undo.undo()
        #expect(bench.times == before && !bench.undo.canUndo)
        bench.undo.redo()
        #expect(bench.times[0] == 900...2_150 && bench.times[2] == 5_100...6_000)
    }

    @Test("With the frames of the video, a snapped edge is the edge of a frame in .ass too")
    func snapFrames() throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.useVariableFrames()
        // FFmpeg wrote the time of frame 9 one millisecond too early.
        bench.tools.setSceneCuts(.init(path: "", times: [899, 2_101]), of: bench.job.uid)
        bench.model.snapToSceneCuts([bench.cues[0].uid], undoManager: bench.undo)
        #expect(bench.times[0] == 900...2_100)
        let mark = try #require(bench.cues[0].frameTiming)
        #expect(mark.start?.ms == 900 && mark.end?.ms == 2_100)
        #expect(bench.model.frameTimingNote?.text == "1 line snapped")
    }

    @Test("Selected lines shift together, by time or by real frames, and one undo brings all of them back")
    func shift() throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        bench.useVariableFrames()
        let before = bench.times
        bench.cues[2].cueLocks = .timing
        #expect(model.shiftCues(bench.all, by: .milliseconds(-250), undoManager: bench.undo) == CueToolResult(changed: 2, skippedLocked: 1))
        #expect(bench.times == [750...1_750, 2_750...3_750, 5_000...6_000] && bench.undo.undoActionName == "Shift −250 ms")
        bench.undo.undo()
        #expect(bench.times == before && !bench.undo.canUndo)
        // Ten frames from 3 s take 1 s. The end is then in the part with short frames.
        model.shiftCues([bench.cues[1].uid], by: .frames(10), undoManager: bench.undo)
        #expect(bench.times[1] == 4_000...4_500)
        #expect(bench.cues[1].frameTiming?.start?.ms == 4_000 && bench.cues[1].userModifiedTiming)
        bench.undo.undo()
        #expect(bench.times == before)
    }

    @Test("Split Cue at Playhead divides times, text and syllables at the frame, in one undo step")
    func split() throws {
        let bench = try Bench(["kimi no koe"]), model = bench.model, cue = bench.cues[0]
        defer { bench.close() }
        bench.useVariableFrames()
        cue.song = SongTag(section: .op, isKaraoke: true)
        cue.karaoke = CueKaraoke(leadCs: 10, syllables: [
            .init(text: "ki", durationCs: 10), .init(text: "mi ", durationCs: 20), .init(text: "no ", durationCs: 20), .init(text: "ko", durationCs: 20),
            .init(text: "e", durationCs: 20),
        ])
        let whole = cue.karaoke
        let uid = try #require(model.splitCue(cue.uid, atFrame: 14, undoManager: bench.undo)), second = try #require(model.fetchCue(uid: uid))
        #expect(cue.startMs == 1_000 && cue.endMs == 1_400 && second.startMs == 1_400 && second.endMs == 2_000)
        #expect(cue.editedText == "kimi" && second.editedText == "no koe" && second.song == cue.song)
        #expect(cue.karaoke?.durationCs == 40 && second.karaoke?.leadCs == 0 && second.karaoke?.durationCs == 60)
        #expect(cue.frameTiming?.end?.ms == 1_400 && second.frameTiming?.start?.ms == 1_400)
        #expect(cue.karaoke?.fits(cue.editedText) == true && second.karaoke?.fits(second.editedText) == true)
        bench.undo.undo()
        #expect(model.fetchCues(for: bench.job.uid).count == 1 && !bench.undo.canUndo)
        let back = try #require(model.fetchCues(for: bench.job.uid).first)
        #expect(back.editedText == "kimi no koe" && back.endMs == 2_000 && back.karaoke == whole)

        #expect(model.splitCue(back.uid, atFrame: 40, undoManager: bench.undo) == nil)
        #expect(model.frameTimingNote?.text == "Move the video into the line first")
        back.cueLocks = .text
        #expect(model.splitCue(back.uid, atFrame: 14, undoManager: bench.undo) == nil && model.lastBatchSkippedLockedCount == 1)
        #expect(model.splitCueAtPlayhead(undoManager: bench.undo) == nil, "There is no video")
        #expect(!bench.undo.canUndo)
    }

    // MARK: Auto-Time Syllables

    @Test("Auto-Time Syllables asks about every open line and adds all tags in one undo step")
    func autoTime() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        bench.cues[1].cueLocks = .timing
        bench.tools.tagStyle = .ko
        model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        #expect(bench.tools.activity == .timingSyllables(line: 1, of: 2))
        await bench.tools.finish()
        #expect(bench.tools.failure == nil && bench.tools.activity == nil)
        #expect(bench.requests().count == 1 && bench.requests().first?.lines?.map(\.startMs) == [1_000, 5_000] && bench.requests().allSatisfy { $0.audioPath == model.stageCache.stage15AudioURL(for: bench.job.uid).path })
        #expect(bench.requests()[0].syllables == ["ki", "mi"])
        for cue in [bench.cues[0], bench.cues[2]] {
            let karaoke = try #require(cue.karaoke)
            #expect(karaoke.leadCs == 5 && karaoke.syllables.map(\.durationCs) == [35, 60] && karaoke.tagStyle == .ko && karaoke.fits(cue.editedText))
        }
        #expect(bench.cues[1].karaokeRaw.isEmpty && bench.tools.note?.text == "2 lines timed · 1 locked line skipped")
        let script = ASSExporter.render([ExportableSubtitleCue(record: bench.cues[0])])
        #expect(script.contains(#",,{\k5}{\ko35}ki {\ko60}mi"#))
        #expect(bench.undo.undoActionName == "Auto-Time Syllables")
        bench.undo.undo()
        #expect(bench.cues.allSatisfy { $0.karaokeRaw.isEmpty } && !bench.undo.canUndo)
        bench.undo.redo()
        #expect(bench.cues[0].karaoke?.leadCs == 5)
    }

    @Test("A worker without the aligner shows a banner that can be dismissed, and changes nothing")
    func notInstalled() async throws {
        let page = try Page(lines: 2, mode: .compact), bench = try Bench()
        defer { page.close(); bench.close() }
        let model = page.model, url = model.stageCache.stage15AudioURL(for: page.cues[0].jobUID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 5_000)).write(to: url)
        model.autoTimeSyllables(of: Set(page.cues.map(\.uid)), launchOverride: try bench.worker("unknown"), undoManager: bench.undo)
        try await page.wait("The banner") { page.describes("Syllables Not Timed") }
        #expect(model.subReviewTools.failure?.detail == KaraokeSyllableAlignmentError.notInstalled.localizedDescription)
        #expect(page.cues.allSatisfy { $0.karaokeRaw.isEmpty } && !bench.undo.canUndo && bench.requests().count == 1)
        try await page.press("Dismiss") { model.subReviewTools.failure == nil }
    }

    @Test("The worker hears about the steps of the Karaoke Pipeline that are on, and nothing about the others")
    func karaokePipeline() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        bench.cues[0].editedText = "きみ"
        bench.tools.pipeline.update("Test") { ($0.dereverb, $0.comparesRawAndDry) = (.bsRoformer, true) }
        model.autoTimeSyllables(of: [bench.cues[0].uid], launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let raw = try #require(bench.requests().first)
        #expect(raw.vocalIsolationModel == nil && raw.dereverbModel == nil && raw.compareRawAndDry == nil && raw.vocalCacheDir == nil)
        #expect(raw.splitMorae == true && raw.model == KaraokeAlignerModel.mmsKaraokeJapanese.rawValue && raw.syllables == ["き", "み"])

        bench.tools.pipeline.update("Test") {
            ($0.vocalIsolation, $0.aligner, $0.splitsMorae) = (.kimVocal2, .qwen3, false)
            ($0.defaultEffect, $0.animationName) = (.animation, "Neon Glow Pulse")
        }
        model.autoTimeSyllables(of: [bench.cues[2].uid], launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let dry = try #require(bench.requests().last)
        #expect(dry.vocalIsolationModel == KaraokeVocalIsolationModel.kimVocal2.repository && dry.dereverbModel == KaraokeDereverbModel.bsRoformer.rawValue)
        #expect(dry.compareRawAndDry == true && dry.splitMorae == false && dry.model == KaraokeAlignerModel.qwen3.rawValue)
        #expect(dry.vocalCacheDir != nil && dry.vocalCacheDir != model.stageCache.stage15VocalIsolatedDirectory(for: bench.job.uid, create: false).path)
        #expect(dry.startMs == KaraokeSongSound.marginMs && !FileManager.default.fileExists(atPath: dry.audioPath))
        let glow = try #require(bench.tools.animations.preset(named: "Neon Glow Pulse")).animation
        #expect(try #require(bench.cues[2].karaoke).style.animation == glow && glow != KaraokeAnimation.none)
        #expect(try #require(bench.cues[0].karaoke).style.animation == KaraokeAnimation.none, "A line that was timed before keeps its look")
    }

    @Test("Without any sound the banner says so, and the worker never starts")
    func noSound() async throws {
        let bench = try Bench(), tools = bench.tools
        defer { bench.close() }
        bench.job.sourcePath = ""
        bench.model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await tools.finish()
        #expect(tools.failure?.title == "Syllables Not Timed" && tools.failure?.detail.contains("Relink it in Capture & Queue") == true)
        #expect(tools.activity == nil && bench.requests().isEmpty && !bench.undo.canUndo)
    }

    @Test("A line that was edited meanwhile stays as it is, and Stop changes no line at all")
    func editedAndStopped() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        bench.cues[0].editedText = "ki mo"
        bench.cues[1].cueLocks = .endTime
        await bench.tools.finish()
        #expect(bench.cues.map { $0.karaokeRaw.isEmpty } == [true, true, false])
        #expect(bench.tools.note?.text == "1 line timed · 2 lines left alone")

        bench.undo.removeAllActions()
        model.autoTimeSyllables(of: [bench.cues[0].uid], launchOverride: try bench.worker(before: "time.sleep(30)"), undoManager: bench.undo)
        #expect(bench.tools.activity != nil)
        bench.tools.stop()
        #expect(bench.tools.activity != nil, "The work stays the active one until its last results are kept")
        await bench.tools.finish()
        #expect(bench.tools.activity == nil && bench.tools.failure == nil && !bench.undo.canUndo && bench.cues[0].karaokeRaw.isEmpty)
    }

    @Test("On the Karaoke page, every line starts and ends with its sound, and one undo restores all of them")
    func karaokePage() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        func line(_ index: Int, _ start: Int) -> KaraokeLine {
            KaraokeLine(index: index, startMs: start, endMs: start + 1_000, text: "君", romaji: "kimi", syllables: [
                KaraokeSyllable(text: "き", romaji: "ki", durationCs: 50), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 50),
            ])
        }
        let document = KaraokeDocument(lines: [line(0, 1_000), line(1, 3_000)])
        model.karaokeJobUID = bench.job.uid
        model.applyKaraokeDocument(document, mediaPath: nil)
        model.autoTimeKaraokeLines(launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let lines = try #require(model.karaokeDocument).lines
        #expect(lines.map(\.startMs) == [1_050, 3_050] && lines.map(\.endMs) == [1_900, 3_900])
        #expect(lines.allSatisfy { $0.syllables.map(\.durationCs) == [35, 50] && $0.timingSource == .aligned })
        #expect(bench.requests().allSatisfy { $0.syllables == ["ki", "mi"] && $0.model == KaraokeAlignerModel.mmsKaraokeJapanese.rawValue })
        bench.undo.undo()
        #expect(model.karaokeDocument?.lines == document.lines)
    }

    // MARK: Karaoke of a line

    @Test("The syllables stay with the sound when only the start of a line moves, and move with the whole line")
    func syllablesFollow() throws {
        let bench = try Bench(), model = bench.model, cue = bench.cues[0]
        defer { bench.close() }
        cue.karaoke = CueKaraoke(leadCs: 20, syllables: [.init(text: "ki ", durationCs: 30), .init(text: "mi", durationCs: 50)])
        model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 100, deltaEndMs: 0, undoManager: bench.undo)
        #expect(cue.karaoke?.leadCs == 10)
        bench.undo.undo()
        #expect(cue.karaoke?.leadCs == 20 && cue.startMs == 1_000)
        model.nudgeCueTiming(uid: cue.uid, deltaStartMs: 100, deltaEndMs: 100, undoManager: bench.undo)
        model.shiftCues([cue.uid], by: .milliseconds(200), undoManager: bench.undo)
        #expect(cue.karaoke?.leadCs == 20 && cue.startMs == 1_300)
        bench.tools.setSceneCuts(.init(path: "", times: [1_200]), of: bench.job.uid)
        model.snapToSceneCuts([cue.uid], undoManager: bench.undo)
        #expect(cue.startMs == 1_200 && cue.karaoke?.leadCs == 30)
    }

    @Test("Styles and tags change timed lines in one undo step, stay away from locked text, and are kept for the next lines")
    func styling() throws {
        let name = "mls-19d-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name)), bench = try Bench(), model = bench.model
        defer { store.removePersistentDomain(forName: name); bench.close() }
        #expect(model.spaceSyllablesEvenly(in: [bench.cues[0].uid, bench.cues[1].uid], undoManager: bench.undo).changed == 2)
        bench.cues[1].cueLocks = .text
        bench.undo.removeAllActions()
        let glow = KaraokeStyle.presets[1]
        model.setKaraokeStyle(glow, of: bench.all, undoManager: bench.undo)
        #expect(bench.cues.map { $0.karaoke?.style.name } == ["Neon Glow", "Classic Fansub", nil])
        bench.undo.undo()
        #expect(bench.cues[0].karaoke?.style == KaraokeStyle() && !bench.undo.canUndo)
        model.setKaraokeTag(.k, of: [bench.cues[0].uid], undoManager: bench.undo)
        #expect(bench.cues[0].karaoke?.tagStyle == .k)
        model.removeKaraokeTiming(from: bench.all, undoManager: bench.undo)
        #expect(bench.cues.allSatisfy { $0.karaokeRaw.isEmpty })
        model.spaceSyllablesEvenly(in: [bench.cues[2].uid], undoManager: bench.undo)
        #expect(bench.cues[2].karaoke?.style == glow && bench.cues[2].karaoke?.tagStyle == .k)

        let tools = SubReviewTools(defaults: store)
        #expect(!tools.showsSpectrogram && tools.styles == KaraokeStyle.presets)
        (tools.showsSpectrogram, tools.tagStyle) = (true, .ko)
        tools.save(KaraokeStyle(name: "Mine", fontSize: 60))
        tools.save(KaraokeStyle(name: "Mine", fontSize: 64))
        let next = SubReviewTools(defaults: store)
        #expect(next.showsSpectrogram && next.tagStyle == .ko && next.style.fontSize == 64 && next.savedStyles.map(\.fontSize) == [64])
        next.delete(styleNamed: "Mine")
        #expect(SubReviewTools(defaults: store).savedStyles.isEmpty)
    }

    @Test("The video shows the syllables when they are sung, although the line shows from the start of its frame")
    func overlay() async throws {
        let bench = try Bench(), model = bench.model, cue = bench.cues[0]
        defer { bench.close() }
        bench.useVariableFrames()
        cue.startMs = 1_050
        cue.karaoke = CueKaraoke(leadCs: 5, syllables: [.init(text: "ki ", durationCs: 40), .init(text: "mi", durationCs: 40)], style: KaraokeStyle.presets[1])
        let line = model.lineSubtitleCue(of: cue), options = try #require(model.lineSubtitleOptions(of: cue.jobUID))
        // The frame starts at 1.000 s, and hundredths before it are safe.
        #expect(line.startMs == 990 && line.karaoke?.leadCs == 11)
        let script = try #require(await LineSubtitle(cue: line, options: options).script())
        #expect(script.contains(#"{\k11}{\kf40}ki {\kf40}mi"#) && script.contains(#"Karaoke Neon Glow Glow,,0,0,0,,{\blur"#))
    }

    @Test("Undo, checkpoints and archives keep the karaoke of a line")
    func storage() throws {
        let bench = try Bench(), cue = bench.cues[0]
        defer { bench.close() }
        cue.karaoke = CueKaraoke(evenly: cue.editedText, durationMs: 1_000, tagStyle: .kf, style: KaraokeStyle.presets[2])
        let raw = cue.karaokeRaw
        #expect(!raw.isEmpty && CueEditState(cue).record.karaokeRaw == raw)
        #expect(CheckpointCueSnapshot(record: cue).karaoke == cue.karaoke && ZGMFXCue(record: cue).karaoke == cue.karaoke)
    }
}

// MARK: - The spectrogram in the page

@Suite("19d Sub Review: Spectrogram", .serialized, .onScreen)
@MainActor
struct SubReviewSpectrogramTests {
    private nonisolated static let small = CGSize(width: 660, height: 508), regular = CGSize(width: 940, height: 708)

    private func page(_ mode: STTCompareViewMode, _ size: CGSize) async throws -> Page {
        let page = try Page(lines: 12, mode: mode), url = page.model.stageCache.stage15AudioURL(for: page.cues[0].jobUID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 20_000)).write(to: url)
        page.model.selectedCueUID = page.cues[0].uid
        page.window.setContentSize(size)
        page.show(STTComparePage(), size: size)
        QuietKeys.shared.cover(page.window)
        return page
    }

    @Test("The menu item shows and hides it in every view, with the scene cuts", arguments: STTCompareViewMode.allCases)
    func shows(_ mode: STTCompareViewMode) async throws {
        let page = try await page(mode, Self.regular), tools = page.model.subReviewTools
        defer { page.close() }
        _ = try await page.field(page.cues[0].editedText)
        #expect(!page.describes("Spectrogram"))
        tools.setSceneCuts(.init(path: "", times: [1_500, 2_500, 90_000]), of: page.cues[0].jobUID)
        tools.showsSpectrogram = true
        // Other tests have a model of their own for the same menu, so it is read before they get a turn.
        #expect(SubReviewMenuState.shared.showsSpectrogram)
        try await page.wait("The spectrogram") { page.describes("Spectrogram") }
        #expect(page.describes("80 hertz to 8 kilohertz, 2 scene cuts"))
        let frame = try #require(page.frame(describedAs: "Spectrogram"))
        #expect(frame.height >= 40 && frame.width >= 200, "\(frame)")
        tools.showsSpectrogram = false
        #expect(!SubReviewMenuState.shared.showsSpectrogram)
        try await page.wait("It is gone") { !page.describes("Spectrogram") }
    }

    @Test("In Classic it is right below the waveform, and every button of the editor stays in sight", arguments: [small, regular])
    func fits(_ size: CGSize) async throws {
        let page = try await page(.classic, size), cue = page.cues[0]
        defer { page.close() }
        cue.song = SongTag(section: .op, isKaraoke: true)
        page.model.subReviewTools.showsSpectrogram = true
        try await page.wait("Both") { page.describes("Spectrogram") && page.describes("Audio waveform timing strip") }
        try await page.settle()
        shoot(page, "classic-\(Int(size.width))")
        let wave = try #require(page.frame(describedAs: "Audio waveform timing strip")), sound = try #require(page.frame(describedAs: "Spectrogram"))
        #expect(abs(wave.minX - sound.minX) <= 1 && abs(wave.width - sound.width) <= 2 && abs(sound.minY - wave.maxY - 4) <= 1, "\(wave) \(sound)")
        let list = try await page.list(), listTop = size.height - list.scrollView.convert(list.scrollView.bounds, to: nil).maxY
        let names = ["Approve Text", "Approve Timing", "Mark as Sign", "Opening", "Ending", "Karaoke", "Auto-Time Syllables", "Combine with Next", "Delete line 1"]
        var frames: [CGRect] = []
        for name in names {
            let frame = try #require(page.frames(name).filter { $0.minY > 100 }.min { $0.minY < $1.minY }, "\(name)")
            #expect(frame.minX >= Space.margin - 1 && frame.maxX <= size.width - Space.margin + 1 && frame.maxY <= listTop, "\(name): \(frame), \(listTop)")
            for (other, place) in zip(names, frames) { #expect(!frame.insetBy(dx: 1, dy: 1).intersects(place), "\(name) and \(other)") }
            frames.append(frame)
        }
        let field = try await page.field(cue.editedText)
        #expect(field.fittingSize.height <= field.bounds.height + 1, "The text is whole")
    }

    @Test("In the smallest window, the tools of a sung line fit into the editor of the gallery", arguments: [small, regular])
    func gallery(_ size: CGSize) async throws {
        let page = try await page(.gallery, size), cue = page.cues[0]
        defer { page.close() }
        cue.song = SongTag(section: .op, isKaraoke: true)
        try await page.wait("The button") { !page.buttons("Auto-Time Syllables").isEmpty }
        try await page.settle()
        shoot(page, "gallery-\(Int(size.width))")
        for name in ["Auto-Time Syllables", "Mark as Sign", "Karaoke", "OP/ED Lyrics…", "Combine with Next", "Delete line 1"] {
            let frame = try #require(page.frames(name).filter { $0.minY > 100 }.first, "\(name)")
            #expect(frame.minX >= Space.margin - 1 && frame.maxX <= size.width - Space.margin + 1 && frame.maxY <= size.height, "\(name): \(frame)")
        }
        // The text changed after the syllables were timed.
        cue.karaoke = CueKaraoke(evenly: cue.editedText, durationMs: 900, tagStyle: .kf, style: KaraokeStyle())
        cue.editedText += "!"
        try await page.wait("The hint") { !page.buttons("The text changed after its syllables were timed. Click to time them again (undo with ⌘Z)").isEmpty }
    }

    private func shoot(_ page: Page, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"], let view = page.window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    @Test("Without the spectrogram, every pane of Classic is where it was")
    func solver() {
        for size in [Self.small, Self.regular, CGSize(width: 1_600, height: 1_000)] {
            let plain = ClassicWorkspaceLayoutSolver(containerSize: size), tall = ClassicWorkspaceLayoutSolver(containerSize: size, hasSpectrogram: true)
            #expect(ClassicWorkspaceLayoutSolver.waveformHeights.contains(plain.layout.waveform.height))
            let pane = tall.layout.waveform.height, parts = ClassicWorkspaceLayoutSolver.strips(in: pane)
            #expect(pane > plain.layout.waveform.height && parts.waveform + parts.spectrogram + 4 == pane)
            #expect(ClassicWorkspaceLayoutSolver.waveformHeights.contains(parts.waveform) && parts.spectrogram >= 40)
            #expect(tall.layout.list.maxY <= size.height && tall.layout.editor.height >= 160, "\(tall.layout.editor)")
        }
    }

    @Test("The shortcut is new, and is in the list of shortcuts")
    func shortcut() {
        #expect(KeyboardShortcutsCatalog.duplicateGlobalShortcuts().isEmpty)
        #expect(KeyboardShortcutsCatalog.allEntries.filter { $0.keyCaps == ["⌥", "⌘", "G"] }.map(\.id) == ["sttcompare.spectrogram"])
    }

    @Test("Shift Times and Karaoke Style open as sheets and change the lines of the page")
    func sheets() async throws {
        let page = try await page(.compact, Self.regular), tools = page.model.subReviewTools, cue = page.cues[0]
        defer { page.close() }
        page.show(ShiftTimesSheet(request: .init(lines: [cue.uid], jobUID: cue.jobUID), undoManager: nil), size: CGSize(width: 360, height: 280))
        try await page.wait("The sheet") { page.describes("Shift Times") && page.isEnabled("Shift") == false }
        shoot(page, "shift")
        page.show(KaraokeStyleSheet(request: .init(lines: [cue.uid], jobUID: cue.jobUID), undoManager: nil), size: CGSize(width: 480, height: 480))
        try await page.wait("The style") { page.describes("Karaoke Style") && page.isEnabled("Apply") == true }
        try await page.press("Save Style") { tools.savedStyles.count == 1 }
        #expect(!page.buttons("Delete Style").isEmpty)
        shoot(page, "style")
    }
}
