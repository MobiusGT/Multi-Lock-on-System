import AppKit
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing

/// All lines, songs and sounds are made for these tests (CC0).
@Suite("21v (S-187) • Work that ends late, partly or wrongly never replaces what the user has", .serialized, .onScreen)
@MainActor
struct Milestone21vAppTests {
    private nonisolated static let worker = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "worker", directoryHint: .isDirectory)
    private nonisolated static var hasWorker: Bool {
        FileManager.default.isExecutableFile(atPath: worker.appending(path: ".venv/bin/python").path)
    }

    private func wait(_ what: Comment, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !done(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(done(), what)
    }

    private func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "mls-21v-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func executable(_ script: String, at url: URL) throws {
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    // MARK: 1. Karaoke

    /// Answers `align_karaoke` with the lines of a document. With `waits`, it writes `asked` and answers when `go` is there.
    private func aligner(_ bench: Bench, _ document: KaraokeDocument, waits: Bool = false) throws -> WorkerLaunchConfiguration {
        let code = """
        import json, os, sys, time
        req = json.load(sys.stdin)
        open("asked", "w").close()
        while \(waits ? "True" : "False") and not os.path.exists("go"): time.sleep(0.01)
        print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"],
                              kind="result", karaokeResult=json.loads(sys.argv[1]))))
        """
        try FileManager.default.createDirectory(at: bench.folder, withIntermediateDirectories: true)
        return WorkerLaunchConfiguration(
            executablePath: "/usr/bin/python3", arguments: ["-c", code, String(decoding: try JSONEncoder().encode(document), as: UTF8.self)],
            workingDirectory: bench.folder
        )
    }

    private func line(_ i: Int, _ source: KaraokeTimingSource, _ durations: [Int] = [50, 50]) -> KaraokeLine {
        KaraokeLine(
            index: i, sourceIndex: i, startMs: 1_000 + 2_000 * i, endMs: 2_000 + 2_000 * i, text: "kumo", japanese: "kumo", romaji: "kumo",
            syllables: [.init(text: "ku", romaji: "ku", durationCs: durations[0]), .init(text: "mo", romaji: "mo", durationCs: durations[1])],
            timingSource: source
        )
    }

    @Test("Without sound, Align & Synthesize keeps locked, aligned and hand-made timing, and an edit during the run keeps the whole document")
    func alignmentFallbackPreservesEarlierTiming() async throws {
        let bench = try Bench(["kumo", "kumo", "kumo"]), model = bench.model
        defer { bench.close() }
        for cue in bench.cues { cue.song = SongTag(section: .op, isKaraoke: true) }
        try bench.container.mainContext.save()
        model.karaokeJobUID = bench.job.uid
        await model.readKaraokeCues()
        model.importKaraokeCues(try #require(model.karaokeCues.blocks.first), undoManager: nil)
        let earlier = KaraokeDocument(songStartMs: 0, songEndMs: 8_000, lines: [line(0, .aligned, [13, 87]), line(1, .manual, [71, 29]), line(2, .estimated)])
        model.applyKaraokeDocument(earlier, mediaPath: nil)
        model.setKaraokeSongSpan(startMs: 0, endMs: 8_000)
        bench.cues[0].cueLocks = .timing
        let estimates = KaraokeDocument(songStartMs: 0, songEndMs: 8_000, lines: (0..<3).map { line($0, .estimated, [45, 55]) })
        let before = try #require(model.karaokeDocument)

        let launch = try aligner(bench, estimates)
        model.alignAndSynthesizeKaraoke(launchOverride: launch, syllableLaunchOverride: launch, undoManager: bench.undo)
        await model.karaokeTask?.value
        let after = try #require(model.karaokeDocument)
        #expect(after.lines[0].syllables == before.lines[0].syllables && after.lines[0].timingSource == .aligned)
        #expect(after.lines[1].syllables == before.lines[1].syllables && after.lines[1].timingSource == .manual)
        #expect(after.lines[2].syllables.map(\.durationCs) == [45, 55], "Estimates may replace estimates")
        #expect(model.karaokeWarnings.contains { $0.contains("Kept earlier timing for 2 lines") }, "\(model.karaokeWarnings)")

        try? FileManager.default.removeItem(at: bench.folder.appending(path: "asked"))
        let slow = try aligner(bench, estimates, waits: true)
        model.alignAndSynthesizeKaraoke(launchOverride: slow, syllableLaunchOverride: slow, undoManager: bench.undo)
        try await wait("The run started") { FileManager.default.fileExists(atPath: bench.folder.appending(path: "asked").path) }
        model.updateKaraokeSyllableDuration(2, syllable: 0, durationCs: 23, undoManager: nil)
        let edited = model.karaokeDocument
        try Data().write(to: bench.folder.appending(path: "go"))
        await model.karaokeTask?.value
        #expect(model.karaokeDocument == edited && !model.karaokeIsAligning)
    }

    @Test("A stopped retry keeps the lines that it finished, but never over a tap or a divider that was moved meanwhile", arguments: [false, true])
    func stoppedRetryKeepsLaterEdits(isEdited: Bool) async throws {
        let bench = try Bench(["ki mi", "no mo"]), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        for cue in bench.cues { cue.karaoke = CueKaraoke(syllables: [.init(text: "ki ", durationCs: 60), .init(text: "mi", durationCs: 40)]) }
        try bench.container.mainContext.save()
        let script = """
        import json, sys, time
        req = json.load(sys.stdin)
        row = req["alignKaraokeSyllables"]["lines"][0]
        s = row["startMs"] // 10
        spans = [dict(text="a", startCs=s+5, endCs=s+35, confidence=0.9), dict(text="b", startCs=s+40, endCs=s+90, confidence=0.8)]
        print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"], kind="progress",
                              karaokeSyllablesResult=dict(model="m", id=row["id"], syllables=spans))), flush=True)
        time.sleep(30)
        """
        let launch = WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: ["-c", script], workingDirectory: bench.folder)
        let original = bench.cues.map(\.karaokeRaw)
        model.retrySyllables(of: bench.all, launchOverride: launch, undoManager: bench.undo)
        try await wait("One line is finished") { model.activityCenter.items.contains { $0.step.hasPrefix("Line 1 of 2") } }

        // The same text and the same start and end, with another divider.
        let tapped = CueKaraoke(syllables: [.init(text: "ki ", durationCs: 21), .init(text: "mi", durationCs: 79)])
        if isEdited { bench.cues[0].karaoke = tapped }
        bench.tools.stop()
        await bench.tools.finish()
        #expect(bench.cues[1].karaokeRaw == original[1] && bench.tools.activity == nil)
        if isEdited {
            #expect(bench.cues[0].karaoke == tapped && !bench.undo.canUndo)
        } else {
            #expect(bench.cues[0].karaoke?.syllables.map(\.durationCs) == [35, 60], "What was finished before Stop stays")
        }
    }

    // MARK: 2. Fill from Foreign Sub

    /// Answers when the test says so, whether its task was cancelled or not.
    private actor SlowTranslator: SubtitleTranslationProviderProtocol {
        nonisolated let backend = SubtitleTranslationBackend.mlsAIProvider
        private var waiting: [(text: String, id: UUID, reply: CheckedContinuation<SubtitleTranslationBatchResponse, any Error>)] = []
        var count: Int { waiting.count }

        func translateBatch(_ request: SubtitleTranslationBatchRequest) async throws -> SubtitleTranslationBatchResponse {
            try await withCheckedThrowingContinuation { waiting.append((request.items[0].tokenizedText, request.items[0].cueID, $0)) }
        }

        func answer(_ place: Int, _ text: String) {
            waiting[place].reply.resume(returning: SubtitleTranslationBatchResponse(
                items: [.init(cueID: waiting[place].id, translatedTokenizedText: text)], providerLabel: "Test"
            ))
        }
    }

    @Test("Fill from Foreign Sub: a run that was stopped or replaced, or whose line changed, never writes")
    func foreignFillStopSupersessionAndInterveningEditNeverCommitLate() async throws {
        let bench = try Bench(["", "", ""]), model = bench.model, state = model.capturePipeline.foreignReference
        defer { bench.close() }
        for cue in bench.cues { cue.foreignReferenceText = "Tenemos que salir." }
        try bench.container.mainContext.save()
        let translator = SlowTranslator()
        func fill(_ place: Int, asked: Int) async throws -> Task<Bool, Never> {
            let task = model.fillCueFromForeignReference(cueUID: bench.cues[place].uid, providerOverride: translator, undoManager: bench.undo)
            for _ in 0..<2_000 where await translator.count < asked { try await Task.sleep(for: .milliseconds(5)) }
            try #require(await translator.count == asked)
            return task
        }

        // Stop, and the answer comes anyway.
        let stopped = try await fill(0, asked: 1)
        state.cancelFill()
        await translator.answer(0, "Too late")
        #expect(await stopped.value == false && bench.cues[0].editedText.isEmpty && state.fillRunID == nil)

        // A newer run takes over. The end of the first one leaves the second one alone.
        let first = try await fill(0, asked: 2), second = try await fill(1, asked: 3), id = state.fillRunID
        await translator.answer(1, "From the first run")
        #expect(await first.value == false && bench.cues[0].editedText.isEmpty)
        #expect(state.fillRunID == id && id != nil && state.fillErrorMessage == nil)
        await translator.answer(2, "We have to leave.")
        #expect(await second.value && bench.cues[1].editedText == "We have to leave." && state.fillRunID == nil)

        // The line got a text, another foreign line or a lock while the model worked.
        let changes: [(SubtitleCue) -> Void] = [
            { $0.editedText = "Typed" }, { $0.foreignReferenceText = "Otra cosa." }, { $0.cueLocks = .text }, { $0.userApprovedText = true },
        ]
        for (place, change) in changes.enumerated() {
            let cue = bench.cues[2]
            (cue.editedText, cue.foreignReferenceText, cue.cueLocks, cue.userApprovedText) = ("", "Tenemos que salir.", [], false)
            let task = try await fill(2, asked: 4 + place)
            change(cue)
            let text = cue.editedText
            await translator.answer(3 + place, "Too late")
            #expect(await task.value == false && cue.editedText == text, "change \(place)")
        }
    }

    // MARK: 3. Songs

    @Test("A scan that was replaced, or whose episode got another Show Preset, changes nothing")
    func songScanRaces() async throws {
        let songs = try Milestone21nAppTests(), model = songs.model, scans = model.subReviewTools.showSongs
        let sound = Milestone21nAppTests.synthSong()
        _ = try await songs.seedSavedOP1WithAudio(songPCM: sound, applyAutomatically: true, masterAutoApply: true)
        let episode = songs.makeEpisode2WithGarbledOP(at: 9_724).job
        let pcm = Milestone21nAppTests.mix(sound, into: Milestone21nAppTests.synthBackground(), atMs: 9_724)
        let before = songs.sortedCueStates(of: episode)
        let other = ShowPreset(name: "Another Show")
        model.container.mainContext.insert(other)

        // The preset changes while the sound is read.
        let switchPreset: @MainActor @Sendable () -> Void = { episode.presetUID = other.uid }
        let banners = await model.runPostExtractionSongScan(for: episode.uid, pcmLoader: {
            await switchPreset()
            return pcm
        }, undoManager: songs.undo)
        #expect(banners.isEmpty && scans.banners[episode.uid] == nil && songs.sortedCueStates(of: episode) == before)
        #expect(model.karaokeSongs(of: episode.uid).isEmpty)
        episode.presetUID = songs.preset.uid

        // The first scan ignores its cancellation and is late. The second one stays the current one.
        let (gate, open) = AsyncStream<Void>.makeStream(), (secondGate, openSecond) = AsyncStream<Void>.makeStream()
        model.schedulePostExtractionSongDetection(for: episode.uid) {
            await Task.detached { for await _ in gate { break } }.value
            return pcm
        }
        try await Task.sleep(for: .milliseconds(50))
        model.schedulePostExtractionSongDetection(for: episode.uid) {
            await Task.detached { for await _ in secondGate { break } }.value
            return pcm
        }
        try await Task.sleep(for: .milliseconds(50))
        open.yield()
        try await Task.sleep(for: .milliseconds(400))
        #expect(scans.banners[episode.uid] == nil && songs.sortedCueStates(of: episode) == before)
        openSecond.yield()
        try await wait("The second scan applies its song") { scans.banners[episode.uid]?.isEmpty == false }
        #expect(songs.sortedCueStates(of: episode) != before)
    }

    @Test("An ending that applies by itself leaves an opening that was timed by hand alone, and Undo of its banner takes back only the ending")
    func endingLeavesOpeningAlone() async throws {
        let songs = try Milestone21nAppTests(), model = songs.model, sound = Milestone21nAppTests.synthSong()
        _ = try await songs.seedSavedOP1WithAudio(songPCM: sound, applyAutomatically: true, masterAutoApply: true, slot: ThemeSlot(.ed, 1))
        let episode = songs.makeEpisode2WithGarbledOP(at: 9_724).job
        let pcm = Milestone21nAppTests.mix(sound, into: Milestone21nAppTests.synthBackground(), atMs: 9_724)

        // The opening of this episode is on the Karaoke page, far from the ending.
        var opening = songs.makeKaraokeDocument(originMs: 200_000)
        for place in opening.lines.indices { opening.lines[place].timingSource = .manual }
        model.karaokeJobUID = episode.uid
        model.applyKaraokeState(ZGMFXKaraokeState(rawLyrics: "opening", songStartMs: 200_000, songEndMs: 216_000, document: opening))
        let page = try #require(model.karaokeDocument), states = songs.sortedCueStates(of: episode)
        songs.undo.removeAllActions()

        let banners = await model.runPostExtractionSongScan(for: episode.uid, pcmLoader: { pcm }, undoManager: songs.undo)
        let banner = try #require(banners.first)
        guard case .applied(let applied, _, _, _) = banner.kind else { return #expect(Bool(false), "\(banner)") }
        #expect(applied.map(\.slot) == [ThemeSlot(.ed, 1)])
        #expect(model.karaokeDocument == page && model.karaokeLyricsText == "opening")
        #expect(songs.sortedCueStates(of: episode) != states)
        let blocks = model.karaokeSongs(of: episode.uid)
        #expect(blocks.map(\.section) == [.ed])

        // Edits after the song came: one line of the ending, and the opening.
        let edited = try #require(model.fetchCues(for: episode.uid).first { cue in cue.song.section == .ed && !states.contains { $0 == CueEditState(cue) } })
        edited.editedText = "My own words"
        model.updateKaraokeSyllableDuration(0, syllable: 0, durationCs: 11, undoManager: nil)
        let opened = model.karaokeDocument
        #expect(model.undoShowSongBanner(bannerID: banner.id, for: episode.uid, undoManager: songs.undo))
        #expect(model.karaokeDocument == opened, "The opening is not part of the ending")
        #expect(model.fetchCue(uid: edited.uid)?.editedText == "My own words")
        #expect(model.karaokeSongs(of: episode.uid).isEmpty)
    }

    // MARK: 4. Stage 1

    @Test("A scan whose FFmpeg failed is an error, also when it had pictures", .enabled(if: HardsubFixture.ffmpeg != nil), .timeLimit(.minutes(1)))
    func failedDecoderIsNoScan() async throws {
        let root = try folder("decoder"), real = try #require(HardsubFixture.ffmpeg)
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = root.appending(path: "ffmpeg"), clip = root.appending(path: "clip.avi"), job = UUID()
        try executable("'\(real)' \"$@\"\nexit 3", at: decoder)
        _ = try HardsubFixture.write(to: clip, frames: 120, lines: [.init("We have to hurry", 24..<96)], pan: 0, codec: HardsubFixture.xvidAVI)
        var engines = EngineConfiguration()
        (engines.stage1Engine, engines.stage1TypesetSweepEnabled) = (.appleVision, false)
        let request = Stage1RunRequest(
            jobUID: job, videoPath: clip.path, codedWidth: 640, codedHeight: 480, sampleAspectRatio: "1:1", frameRate: HardsubFixture.fps,
            durationSeconds: 5,
            preset: ShowPresetSnapshot(
                sourceLanguage: "eng", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone,
                exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: []
            ),
            engines: engines, ffmpegPath: decoder.path, cacheRootDirectory: root, stage1Fingerprint: "test", probedChapters: []
        )
        await #expect { try await Stage1Runner.run(request: request, processBox: ActiveProcessBox()) { _ in } } throws: {
            if case Stage1RunnerError.ffmpegFailed(3) = $0 { true } else { false }
        }
        #expect(StageCacheManager(rootDirectory: root).loadStage1Cues(jobUID: job) == nil)
    }

    @Test("A bitmap subtitle without its image keeps its place and its times, and Flagged Review shows it")
    func missingCropIsFlagged() async throws {
        let bench = try Bench(["An older line"]), root = try folder("crops")
        defer { bench.close(); try? FileManager.default.removeItem(at: root) }
        let items = (1...3).map {
            WorkerBitmapCueOutput(index: $0, startMs: $0 * 1_000, endMs: $0 * 1_000 + 800, zone: "bottom", cropFilename: "\($0).png",
                                  cropPath: root.appending(path: "\($0).png").path)
        }
        for place in [1, 3] { try Data([1]).write(to: root.appending(path: "\(place).png")) }
        let (cues, _) = try await Stage1BitmapRunner.recognizeDecodedBitmapCues(
            items, cropsDir: root, languages: ["en-US"], customWords: [], recognize: { url, _, _ in (url.lastPathComponent, 0.9) }, onProgress: { _ in }
        )
        #expect(cues.map(\.rawText) == ["1.png", "", "3.png"] && cues.map(\.startMs) == [1_000, 2_000, 3_000])
        #expect(cues.map(\.isMissingLineProbe) == [false, true, false])
        #expect(bench.model.syncSubtitleCues(from: cues, for: bench.job))
        let stored = bench.model.fetchCues(for: bench.job.uid).sorted { $0.startMs < $1.startMs }
        #expect(stored.map(\.isMissingLineProbe) == [false, true, false] && stored[1].endMs == 2_800)

        for item in items { try? FileManager.default.removeItem(atPath: item.cropPath) }
        await #expect(throws: Stage1BitmapRunnerError.self) {
            try await Stage1BitmapRunner.recognizeDecodedBitmapCues(
                items, cropsDir: root, languages: ["en-US"], customWords: [], recognize: { _, _, _ in ("", 0) }, onProgress: { _ in }
            )
        }
    }

    @Test("Stop ends the FFmpeg that copies a bitmap track, and leaves no half of it", .timeLimit(.minutes(1)))
    func stoppedDemuxCleansUp() async throws {
        let root = try folder("demux")
        defer { try? FileManager.default.removeItem(at: root) }
        let ffmpeg = root.appending(path: "ffmpeg"), pid = root.appending(path: "pid"), out = root.appending(path: "out", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try executable("for last; do :; done\necho half > \"$last\"\necho $$ > '\(pid.path)'\nexec /bin/sleep 60", at: ffmpeg)
        let target = out.appending(path: "extracted.sup"), started = ContinuousClock.now
        let task = Task {
            try await Stage1BitmapRunner.extractEmbeddedBitmapTrack(
                ffmpegPath: ffmpeg.path, inputPath: "/tmp/none.mkv", subtitleTrackIndex: 0, isVobSub: false, outputURL: target
            )
        }
        try await wait("FFmpeg runs") { (try? String(contentsOf: pid, encoding: .utf8))?.hasSuffix("\n") == true }
        let id = try #require(pid_t(String(contentsOf: pid, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(ContinuousClock.now - started < .seconds(30))
        try await wait("FFmpeg ended") { kill(id, 0) != 0 }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
    }

    // MARK: 5. Sound

    @Test("Previews refuse broken, foreign and endless WAV files, and Stop ends their FFmpeg", .timeLimit(.minutes(1)))
    func wavePreviewRejectsMalformedAndOversizedFramesAndCancelsExtraction() async throws {
        let root = try folder("wave"), url = root.appending(path: "a.wav")
        defer { try? FileManager.default.removeItem(at: root) }
        func little(_ value: UInt32, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        func chunk(_ name: String, _ body: Data, says size: Int? = nil) -> Data {
            Data(name.utf8) + little(UInt32(size ?? body.count), 4) + body + (body.count.isMultiple(of: 2) ? Data() : Data([0]))
        }
        func format(_ tag: UInt32 = 1, _ channels: UInt32 = 1, _ rate: UInt32 = 16_000, _ bits: UInt32 = 16) -> Data {
            little(tag, 2) + little(channels, 2) + little(rate, 4) + little(rate * channels * bits / 8, 4) + little(channels * bits / 8, 2) + little(bits, 2)
        }
        func slice(_ chunks: [Data], _ start: Int = 0, _ end: Int = 1_000) throws -> Data? {
            let body = Data("WAVE".utf8) + chunks.reduce(Data(), +)
            try (Data("RIFF".utf8) + little(UInt32(body.count), 4) + body).write(to: url)
            return AudioClipPlayerService.slicePCM16Wave(at: url, startMs: start, endMs: end)
        }
        let sound = Data((0..<32_000).map { UInt8(truncatingIfNeeded: $0) })
        // One second, also after a chunk of an odd length with its padding.
        #expect(try slice([chunk("fmt ", format()), chunk("data", sound)])?.dropFirst(44) == sound)
        #expect(try slice([chunk("LIST", Data([1, 2, 3])), chunk("fmt ", format()), chunk("data", sound)], 250, 500)?.dropFirst(44) == sound[8_000..<16_000])
        for bad in [format(3), format(1, 2), format(1, 1, 48_000), format(1, 1, 16_000, 8), Data(format().prefix(12))] {
            #expect(try slice([chunk("fmt ", bad), chunk("data", sound)]) == nil)
        }
        #expect(try slice([chunk("data", sound)]) == nil, "No format")
        #expect(try slice([chunk("fmt ", format()), chunk("data", sound, says: 900_000)]) == nil, "The file ends too early")
        #expect(try slice([chunk("fmt ", format()), chunk("data", Data(sound.dropLast()))]) == nil, "Half a sample")
        let good = [chunk("fmt ", format()), chunk("data", sound)]
        for (start, end) in [(-5, 100), (500, 500), (0, Int.max), (Int.max - 1, Int.max), (0, AudioClipPlayerService.longestSnippetMs + 1)] {
            #expect(try slice(good, start, end) == nil, "\(start)...\(end)")
        }

        // Sizes that do not fit into the 32 bits of a header.
        #expect(AudioClipPlayerService.waveHeader(byteCount: 32_000, sampleRate: 16_000, channels: 1, bitsPerSample: 16)?.count == 44)
        for bytes in [Int(UInt32.max) - 1, Int(UInt32.max) + 1, -2, 3] {
            #expect(AudioClipPlayerService.waveHeader(byteCount: bytes, sampleRate: 16_000, channels: 1, bitsPerSample: 16) == nil)
        }
        #expect(AudioClipPlayerService.waveHeader(byteCount: 0, sampleRate: .max, channels: 8, bitsPerSample: 32) == nil)
        #expect(AudioClipPlayerService.waveHeader(byteCount: 0, sampleRate: 16_000, channels: .max, bitsPerSample: 32) == nil)

        let ffmpeg = root.appending(path: "ffmpeg"), pid = root.appending(path: "pid")
        try executable("echo $$ > '\(pid.path)'\nexec /bin/sleep 60", at: ffmpeg)
        let task = Task {
            await AudioClipPlayerService.snippet(ffmpegPath: ffmpeg.path, videoPath: url.path, audioTrackIndex: 0, startMs: 0, endMs: 1_000)
        }
        try await wait("FFmpeg runs") { (try? String(contentsOf: pid, encoding: .utf8))?.hasSuffix("\n") == true }
        let id = try #require(pid_t(String(contentsOf: pid, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        task.cancel()
        #expect(await task.value == nil)
        try await wait("FFmpeg ended") { kill(id, 0) != 0 }
    }

    // MARK: 6. Stage 2.5

    @Test("Answers of an unfinished Stage 2.5 reach the lines but never the cache that a later run reuses", .enabled(if: hasWorker))
    func partialPausedAndCancelledEnrichmentPreservesAnswersAndCannotPoisonCache() async throws {
        let studio = try Studio(), model = studio.model, job = studio.job, cues = studio.cues
        defer { studio.close() }
        model.engines.configuration.translatorEngine = .localLLM
        model.engines.configuration.romanizerEngine = .disabled
        let heard = zip(cues, ["夜を越えて", "風の声", "星の道", "朝が来る"]).map {
            CachedSTTSegment(startMs: $0.startMs, endMs: $0.endMs, language: "jpn", text: $1, cueID: $0.uid.uuidString)
        }
        let inputs = model.stageCacheInputs(for: job), fingerprint = StageCacheManager.computeFingerprints(inputs: inputs).stage25
        let published = model.stageCache.stage25EnrichURL(for: job.uid)
        func run(_ replies: [String], isCurrent: @escaping @MainActor @Sendable () -> Bool = { true }) async throws -> Stage25RunOutcome {
            try await Stage25Runner.run(
                request: Stage25RunRequest(
                    jobUID: job.uid, sttSegments: heard, preset: inputs.preset, honorificsPolicy: .keep, engines: model.engines.configuration,
                    resolvedBaseURL: nil, fallbackEngine: nil, fallbackModel: nil, fallbackBaseURL: nil,
                    launchConfiguration: .venvPython(workerDirectory: Self.worker), cacheRootDirectory: studio.folder,
                    stage25Fingerprint: fingerprint, mockBatchResponses: replies
                ),
                processBox: WorkerProcessBox(), isCurrent: isCurrent, onProgress: { _ in }
            )
        }
        func answers(_ rows: [(Int, String)]) -> String { rows.map { #"{"id":"\#($0.0)","en":"\#($0.1)"}"# }.joined(separator: "\n") }

        cues[1].sttEnglish = "An older answer"
        let asked = Dictionary(uniqueKeysWithValues: cues.map { ($0.uid, AppModel.CueSpeech($0)) })
        let partial = try await run([answers([(1, "Past the night"), (3, "Road of stars"), (4, "Morning comes")]), "", ""])
        #expect(partial.missingLines.map(\.cueID) == [cues[1].uid.uuidString])
        #expect(!FileManager.default.fileExists(atPath: published.path) && model.stageCache.loadStage25Enrichment(jobUID: job.uid) == nil)

        // Somebody corrects a line during the run.
        cues[2].sttEnglish = "My own words"
        model.finishStage25Extraction(jobUID: job.uid, outcome: partial, error: nil, asked: asked)
        #expect(cues.map(\.sttEnglish) == ["Past the night", "An older answer", "My own words", "Morning comes"])
        #expect(job.status == .completed && model.capturePipeline.missingLines[job.uid] == partial.missingLines)

        // A run that nobody waits for any more is complete, but not published.
        await #expect(throws: CancellationError.self) { try await run([answers([(2, "Voice of the wind")])], isCurrent: { false }) }
        #expect(model.stageCache.loadStage25Enrichment(jobUID: job.uid) == nil)

        let whole = try await run([answers([(2, "Voice of the wind")])])
        #expect(whole.missingLines.isEmpty && whole.segments.map(\.englishTranslation) == ["Past the night", "Voice of the wind", "Road of stars", "Morning comes"])
        #expect(model.stageCache.loadStage25Enrichment(jobUID: job.uid)?.count == 4)
    }

    // MARK: 7. AI Drafts

    @Test("An AI Draft that ends after an edit, an approval or another source, or without every line, keeps the rows and their undo")
    func partialDraftRetryAndConcurrentApprovalPreservePreviousRows() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try FileManager.default.createDirectory(at: bench.folder, withIntermediateDirectories: true)
        model.engines.configuration.stage35Engine = .geminiAPI
        let source = (1...2).map { WorkerAIDraftCueInput(id: "\($0)", index: $0, startMs: $0 * 1_000, endMs: $0 * 1_000 + 900, text: "行くぞ") }
        model.aiDraftsSourceKind = .importedFile
        model.aiDraftsImportedCues = source
        func launch(_ lines: Int) -> WorkerLaunchConfiguration {
            let script = """
            import json, os, sys, time
            req = json.load(sys.stdin)
            open("asked", "w").close()
            while not os.path.exists("go"): time.sleep(0.01)
            cues = [dict(id=c["id"], index=c["index"], startMs=c["startMs"], endMs=c["endMs"], sourceText=c["text"], englishText="New " + c["id"],
                         romajiText="iku zo", speakerLabel="", confidence="high") for c in req["generateAIDraft"]["cues"][:\(lines)]]
            print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"], kind="result",
                                  aiDraftResult=dict(cues=cues, provider="p", model="m", batchesProcessed=1, retriedForScript=False, memoryReleased=False))))
            """
            return WorkerLaunchConfiguration(executablePath: "/usr/bin/python3", arguments: ["-c", script], workingDirectory: bench.folder)
        }
        let asked = bench.folder.appending(path: "asked"), go = bench.folder.appending(path: "go")
        func generate(lines: Int = 2, _ meanwhile: () -> Void = {}) async throws {
            for url in [asked, go] { try? FileManager.default.removeItem(at: url) }
            model.generateAIDraft(launchOverride: launch(lines), mockResponses: [])
            try #require(model.aiDraftsIsGenerating, "\(model.aiDraftsErrorMessage ?? "")")
            try await wait("The run started") { FileManager.default.fileExists(atPath: asked.path) }
            meanwhile()
            try Data().write(to: go)
            try await wait("The run ended") { !model.aiDraftsIsGenerating }
        }

        try await generate()
        #expect(model.aiDraftsRows.map(\.englishText) == ["New 1", "New 2"] && model.aiDraftsErrorMessage == nil)
        let epoch = model.aiDraftsUndoEpoch
        bench.undo.groupsByEvent = false

        for (place, change) in [
            { model.updateAIDraftEnglishText(rowID: "1", text: "Mine", undoManager: nil) },
            { model.toggleAIDraftTextApproval(rowID: "2", undoManager: bench.undo) },
            { model.aiDraftsImportedCues[1].text = "別の行" },
        ].enumerated() {
            var rows = model.aiDraftsRows
            if place == 1 { bench.undo.beginUndoGrouping() }
            try await generate { change(); rows = model.aiDraftsRows }
            if place == 1 { bench.undo.endUndoGrouping() }
            #expect(model.aiDraftsRows == rows && model.aiDraftsUndoEpoch == epoch && model.aiDraftsErrorMessage != nil, "change \(place)")
        }
        #expect(model.aiDraftsRows[0].englishText == "Mine" && model.aiDraftsRows[1].userApprovedText)
        bench.undo.undo()
        #expect(!model.aiDraftsRows[1].userApprovedText, "The approval can still be undone")

        let rows = model.aiDraftsRows
        try await generate(lines: 1)
        #expect(model.aiDraftsRows == rows && model.aiDraftsUndoEpoch == epoch && model.aiDraftsErrorMessage?.contains("1 of 2") == true)
        try await generate()
        #expect(model.aiDraftsRows.map(\.englishText) == ["New 1", "New 2"] && model.aiDraftsUndoEpoch == epoch &+ 1 && model.aiDraftsErrorMessage == nil)
    }

    // MARK: 8. The folders of the worker

    @Test("The worker learns its trusted folders from the app, and no request or credential rule takes them away")
    func trustedFolders() throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let root = try #require(model.workerSync.cacheRoot())
        #expect(root == model.projectStorage.cacheRoot && model.stageCache.stage15AudioURL(for: bench.job.uid).path.hasPrefix(root.path + "/"))
        var launch = try bench.worker()
        try launch.trust([root, root, FileManager.default.temporaryDirectory])
        let key = WorkerLaunchConfiguration.trustedRootsKey, text = try #require(launch.environmentOverrides[key])
        let paths = try JSONDecoder().decode([String].self, from: Data(text.utf8))
        #expect(paths.count == 2 && paths.allSatisfy { $0.hasPrefix("/") })
        launch.clearEndpointCredentials()
        #expect(launch.environmentOverrides[key] == text && launch.scoped(to: .primary).environmentOverrides[key] == text)
        let request = WorkerRequest.alignKaraokeSyllables(.init(audioPath: "/etc/a.wav", startMs: 0, endMs: 100, text: "a", syllables: ["a"], model: .qwen3, language: nil))
        #expect(try launch.validated(for: request).environmentOverrides[key] == text)
    }

    // MARK: 10. Scrolling

    @Test("Rows that scroll by get no new tracking areas and no hover, and everything is back a moment after the list rests",
          arguments: [STTCompareViewMode.classic, .compact, .detailed])
    func liveScrollDefersTooltips(_ mode: STTCompareViewMode) async throws {
        let page = try Page(lines: 200, mode: mode)
        defer { page.close() }
        for cue in page.cues { cue.isVerified = true }
        let list = try await page.list(), scroll = try #require(list.scrollView as? ReusedRowScrollView), rows = scroll.rows
        try await page.settle()
        func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: scroll) }
        func move(_ offset: CGFloat) {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        // A jump of the page is no live scrolling.
        move(300)
        #expect(!rows.isLiveScrolling && rows.waitingRowCount == 0)

        post(NSScrollView.willStartLiveScrollNotification)
        #expect(rows.isLiveScrolling)
        for step in 1...20 {
            move(300 + CGFloat(step) * 40)
            post(NSScrollView.didLiveScrollNotification)
            page.window.contentView?.layoutSubtreeIfNeeded()
        }
        let row = try #require(rows.subviews.first { "\(type(of: $0))".contains("Host") && scroll.contentView.bounds.contains($0.frame) }), areas = row.trackingAreas
        row.updateTrackingAreas()
        #expect(row.trackingAreas == areas && rows.waitingRowCount > 0)
        let middle = scroll.contentView.convert(CGPoint(x: row.frame.midX, y: row.frame.midY), from: rows)
        #expect(rows.hitTest(middle, for: .mouseMoved) === rows, "Hovering ends at the list")
        for event in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel] {
            #expect(rows.hitTest(middle, for: event)?.isDescendant(of: row) == true, "\(event) finds its row")
        }
        func isSpoken() -> Bool {
            let sight = scroll.contentView.bounds, shown = rows.subviews.filter { !$0.isHidden && sight.intersects($0.frame) }
            return !shown.isEmpty && (rows.accessibilityChildren()?.count ?? 0) >= shown.count
        }
        #expect(isSpoken(), "VoiceOver reads the rows while they scroll")

        // The rest is not over before its delay, and a new scroll starts it again.
        post(NSScrollView.didEndLiveScrollNotification)
        #expect(rows.isLiveScrolling)
        post(NSScrollView.willStartLiveScrollNotification)
        try await Task.sleep(for: ReusedRows.hoverDelay * 2)
        #expect(rows.isLiveScrolling)
        post(NSScrollView.didEndLiveScrollNotification)
        try await page.wait("The list rests") { !rows.isLiveScrolling }
        #expect(rows.waitingRowCount == 0 && isSpoken())
        #expect(rows.hitTest(middle, for: .mouseMoved)?.isDescendant(of: row) == true)
        try await page.settle()
        #expect(!row.trackingAreas.isEmpty)

        // A wheel with notches never says that it ended.
        post(NSScrollView.didLiveScrollNotification)
        #expect(rows.isLiveScrolling)
        try await page.wait("The wheel rests") { !rows.isLiveScrolling }
    }

    @Test("20q: a scrolling whose end AppKit leaves out gives hover and help back", arguments: ["key", "app", "time", "window"])
    func missingEndOfScrolling(_ reason: String) async throws {
        let page = try Page(lines: 200, mode: .classic)
        defer { page.close() }
        for cue in page.cues { cue.isVerified = true }
        let list = try await page.list(), scroll = try #require(list.scrollView as? ReusedRowScrollView), rows = scroll.rows
        try await page.settle()
        func post(_ name: Notification.Name, _ object: Any) { NotificationCenter.default.post(name: name, object: object) }
        func move(_ offset: CGFloat) {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            post(NSScrollView.didLiveScrollNotification, scroll)
        }
        func isRestored(_ comment: Comment) throws {
            #expect(!rows.isLiveScrolling && rows.waitingRowCount == 0, comment)
            let row = try #require(rows.subviews.first { "\(type(of: $0))".contains("Host") && scroll.contentView.bounds.contains($0.frame) })
            let middle = scroll.contentView.convert(CGPoint(x: row.frame.midX, y: row.frame.midY), from: rows)
            #expect(rows.hitTest(middle, for: .mouseMoved)?.isDescendant(of: row) == true && !row.trackingAreas.isEmpty, comment)
        }

        post(NSScrollView.willStartLiveScrollNotification, scroll)
        for step in 1...10 { move(CGFloat(step) * 40) }
        rows.subviews.forEach { $0.updateTrackingAreas() }
        #expect(rows.isLiveScrolling && rows.waitingRowCount > 0)
        switch reason {
        case "key":
            let other = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true)
            other.isReleasedWhenClosed = false
            post(NSWindow.didResignKeyNotification, other)
            #expect(rows.isLiveScrolling, "Another window does not count")
            post(NSWindow.didResignKeyNotification, page.window)
        case "app": post(NSApplication.didResignActiveNotification, NSApplication.shared)
        case "window":
            // The list goes to another window. The old one says nothing to it any more, and the new one does.
            let other = NSWindow(contentRect: page.window.frame, styleMask: .borderless, backing: .buffered, defer: true)
            other.isReleasedWhenClosed = false
            let home = try #require(scroll.superview), frame = scroll.frame
            other.contentView?.addSubview(scroll)
            #expect(!rows.isLiveScrolling)
            post(NSScrollView.willStartLiveScrollNotification, scroll)
            post(NSWindow.didResignKeyNotification, page.window)
            #expect(rows.isLiveScrolling)
            post(NSWindow.didResignKeyNotification, other)
            #expect(!rows.isLiveScrolling)
            home.addSubview(scroll)
            scroll.frame = frame
            return
        default:
            // Every step starts the wait again, so a long scrolling never gets its hover back too early.
            for step in 1...12 {
                try await Task.sleep(for: ReusedRows.endlessDelay / 8)
                move(400 + CGFloat(step) * 20)
                #expect(rows.isLiveScrolling, "step \(step)")
            }
            let last = ContinuousClock.now
            try await page.wait("The wait is over") { !rows.isLiveScrolling }
            #expect(ContinuousClock.now - last > ReusedRows.endlessDelay / 2)
        }
        try isRestored("\(reason)")

        // The same scrolling can go on, and the next one works as always.
        move(700)
        #expect(rows.isLiveScrolling)
        try await page.wait("The steps rest") { !rows.isLiveScrolling }
        post(NSScrollView.willStartLiveScrollNotification, scroll)
        #expect(rows.isLiveScrolling)
        post(NSScrollView.didEndLiveScrollNotification, scroll)
        try await page.wait("The list rests") { !rows.isLiveScrolling }
        try isRestored("next")
    }

    @Test("Help is there again for the line that a row shows after scrolling")
    func helpAfterScrolling() async throws {
        let page = try Page(lines: 120, mode: .compact)
        defer { page.close() }
        for cue in page.cues { cue.isVerified = true }
        let list = try await page.list(), scroll = try #require(list.scrollView as? ReusedRowScrollView)
        try await page.settle()
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        for step in 1...30 {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: CGFloat(step) * 60))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(4))
        }
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        try await page.wait("The list rests") { !scroll.rows.isLiveScrolling }
        try await page.settle()
        let sight = scroll.convert(scroll.bounds, to: nil), height = page.window.contentLayoutRect.height
        let marks = page.frames(describedAs: LineMark.verified.help).filter { $0.minY > height - sight.maxY + 40 && $0.maxY < height - sight.minY - 40 }
        let mark = try #require(marks.first)
        #expect(page.help(at: CGPoint(x: mark.midX, y: mark.midY)) == LineMark.verified.help)
    }
}
