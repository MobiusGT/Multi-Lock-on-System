import AppKit
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI
import Testing

@MainActor
@Suite("22e Vocal lanes", .serialized, .onScreen)
struct Milestone22eAppTests {
    private func line(_ index: Int, _ startMs: Int, _ endMs: Int, lane: String? = nil, text: String = "ki mi") -> KaraokeLine {
        KaraokeLine(
            index: index, startMs: startMs, endMs: endMs, text: text, romaji: text,
            syllables: text.split(separator: " ").map { .init(text: String($0), romaji: String($0), durationCs: 40) }, vocalLane: lane
        )
    }

    // MARK: Held notes

    @Test("An end that the aligner heard is not filled up to the end of the cue", arguments: [true, false])
    func heldNotes(_ detects: Bool) throws {
        let request = SyllableRequest(target: .line(0), text: "ki mi", syllables: ["ki", "mi"], startMs: 1_000, endMs: 2_000)
        let result = WorkerAlignKaraokeSyllablesResult(model: "mms", syllables: [
            .init(text: "ki", startSeconds: 1, endSeconds: 1.3, confidence: 0.9), .init(text: "mi", startSeconds: 1.3, endSeconds: 1.7, confidence: 0.9),
        ])
        var batch = SyllableBatch()
        batch.record(result, for: request, line: .init(id: "0", startMs: 1_000, endMs: 2_000, text: "ki mi", syllables: ["ki", "mi"]), detectHeldNotes: detects)
        #expect(try #require(batch.found[.line(0)]).durations == (detects ? [30, 40] : [30, 70]))
        // Without the option it is the call of before.
        var usual = SyllableBatch()
        usual.record(result, for: request, line: .init(id: "0", startMs: 1_000, endMs: 2_000, text: "ki mi", syllables: ["ki", "mi"]))
        #expect(usual.found[.line(0)]?.durations == [30, 70])
    }

    @Test("The option of the page decides it for a whole run", arguments: [true, false])
    func heldNotesInARun(_ detects: Bool) async throws {
        let bench = try Bench()
        defer { bench.close() }
        try bench.writeSound()
        bench.tools.pipeline.update("Test") { $0.detectHeldNotes = detects }
        bench.model.autoTimeSyllables(of: bench.all, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        // The worker finds the last syllable from 400 to 900 ms, in lines of one second.
        #expect(bench.cues.compactMap { $0.karaoke?.syllables.last?.durationCs } == Array(repeating: detects ? 50 : 60, count: 3))
    }

    // MARK: Lanes

    @Test("Another lane is one undo step and takes the overlap away")
    func changeLane() throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        model.applyKaraokeDocument(KaraokeDocument(lines: [line(0, 1_000, 3_000), line(1, 2_000, 4_000)]), mediaPath: nil)
        func flagged() -> [Int] { model.karaokeTimingReview.karaokeFlags(for: model.karaokeDocument?.lines ?? []).map(\.id) }
        #expect(flagged() == [0, 1])
        let before = model.karaokeDocument
        model.updateKaraokeLineVocalLane(0, lane: "Vocalist A", undoManager: nil)
        #expect(flagged() == [0, 1], "Nobody said who sings the other line")
        let named = model.karaokeDocument
        model.updateKaraokeLineVocalLane(1, lane: " Vocalist B ", undoManager: bench.undo)
        #expect(model.karaokeLine(withIndex: 1)?.vocalLane == "Vocalist B" && flagged().isEmpty)
        #expect(bench.undo.undoActionName == "Change Vocal Lane")
        bench.undo.undo()
        #expect(model.karaokeDocument == named && flagged() == [0, 1])
        bench.undo.redo()
        #expect(flagged().isEmpty)
        // The same lane again, or an empty one for none, is no step.
        bench.undo.removeAllActions()
        model.updateKaraokeLineVocalLane(1, lane: "Vocalist B", undoManager: bench.undo)
        #expect(!bench.undo.canUndo)
        for index in 0...1 { model.updateKaraokeLineVocalLane(index, lane: "", undoManager: nil) }
        #expect(model.karaokeDocument == before)
    }

    @Test("The worker hears who sings each line of a pasted song")
    func request() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        #expect(SyllableRequest.songLine(line(0, 0, 1_000, lane: "Harmony"), row: nil).lane == "Harmony")
        model.karaokeJobUID = bench.job.uid
        model.setKaraokeSongSpan(startMs: 500, endMs: 8_000)
        let lines = [line(0, 1_000, 3_000, lane: "Vocalist A"), line(1, 2_000, 4_000, lane: "Vocalist B"), line(2, 5_000, 6_000)]
        model.applyKaraokeDocument(KaraokeDocument(lines: lines), mediaPath: nil)
        model.autoTimeKaraokeLines(launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.wholeSong == true && request.lines?.map(\.lane) == ["Vocalist A", "Vocalist B", nil])
        #expect(model.karaokeDocument?.lines.map(\.vocalLane) == ["Vocalist A", "Vocalist B", nil], "New times keep the singers")
    }

    @Test("Align & Synthesize keeps the singer of a lyric that is still there")
    func synthesis() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        try bench.writeSound()
        model.karaokeJobUID = bench.job.uid
        model.karaokeLyricsText = "ki mi\nno mo"
        model.setKaraokeSongSpan(startMs: 500, endMs: 8_000)
        let fresh = KaraokeDocument(lines: [line(0, 1_000, 3_000), line(1, 2_000, 4_000, text: "no mo")])
        var old = fresh
        (old.lines[0].text, old.lines[0].vocalLane, old.lines[1].vocalLane) = ("so ra", "Vocalist A", "Vocalist B")
        model.applyKaraokeDocument(old, mediaPath: nil)
        try JSONEncoder().encode(fresh).write(to: bench.folder.appending(path: "fresh.json"))
        let worker = try bench.worker(before: """
        with open("fresh.json") as f:
            print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"],
                                  kind="result", karaokeResult=json.load(f))), flush=True)
        sys.exit(0)
        """)
        model.alignAndSynthesizeKaraoke(launchOverride: worker, syllableLaunchOverride: try bench.worker(), enforceReadiness: false)
        await model.karaokeTask?.value
        #expect(bench.requests().last?.lines?.map(\.lane) == [nil, "Vocalist B"])
        #expect(model.karaokeDocument?.lines.map(\.vocalLane) == [nil, "Vocalist B"])
    }

    @Test("Each line has a Lane menu, and a singer beside it only when it has one", .timeLimit(.minutes(1)))
    func menu() async throws {
        let page = try Page(lines: 1, mode: .compact), model = page.model
        defer { page.close() }
        model.applyKaraokeDocument(KaraokeDocument(lines: [line(0, 1_000, 3_000), line(1, 2_000, 4_000)]), mediaPath: nil)
        let size = CGSize(width: 880, height: 560)
        page.show(KaraokePage().background(Color(nsColor: .windowBackgroundColor)), size: size)
        try await page.selectKaraoke(.lines) { page.describes("Overlap") }
        #expect(page.describes("Single Lane") && !page.describes("Vocalist A"))
        model.updateKaraokeLineVocalLane(0, lane: "Vocalist A", undoManager: nil)
        model.updateKaraokeLineVocalLane(1, lane: "Vocalist B", undoManager: nil)
        try await page.wait("The singers instead of the overlap") { page.describes("Vocalist A") && !page.describes("Overlap") }
        for _ in 0..<3 { try await page.settle() }
        KaraokeLibraryUITests.shoot(page.window.contentView, "lanes")
        await model.teardownAllPlaybackControllers()
    }

    // MARK: Pictures

    private func ink(_ render: KaraokeRender, at seconds: Double) async throws -> Int {
        let request = ASSBitmapRasterizationRequest(
            script: .string(KaraokeEngine.script(render, title: "Duet")), canvasSize: VideoSize(width: 1_280, height: 720), times: .seconds([seconds]),
            configuration: PsychoFramePlayerController.makeBatchInspectionConfiguration()
        )
        var count = 0
        for try await frame in PsychoFrameTools.rasterizeASSBitmaps(request) where !frame.isEmpty {
            frame.rgbaData.withUnsafeBytes { raw in
                for y in 0..<frame.height { for x in 0..<frame.width where raw[y * frame.bytesPerRow + x * 4 + 3] > 200 { count += 1 } }
            }
        }
        return count
    }

    /// Two texts on top of each other show fewer pixels than each of them alone.
    @Test("libass draws the texts of two singers clear of each other", arguments: KaraokeLayoutMode.allCases, [false, true])
    func picture(_ layout: KaraokeLayoutMode, animated: Bool) async throws {
        var config = KaraokeRenderConfig()
        (config.videoWidth, config.videoHeight, config.layout, config.showTranslation) = (1_280, 720, layout, true)
        if animated { config.animation = KaraokeAnimation(beats: [.pop: .init()]) }
        config.applyMeasuredAdvanceRatios()
        func duet(_ lanes: [String?]) -> KaraokeRender {
            KaraokeEngine.render(KaraokeDocument(lines: lanes.enumerated().map { number, lane in
                KaraokeLine(
                    index: number, startMs: 1_000 + number * 10, endMs: 4_000 + number * 10, text: "そらのこえ", romaji: "sora no koe",
                    translation: number == 0 ? "The voice of the sky" : "It calls out to me",
                    syllables: zip(["そ", "ら", "の", "こ", "え"], ["so", "ra", "no", "ko", "e"]).map { .init(text: $0, romaji: $1, durationCs: 60, spaceBefore: ["no", "ko"].contains($1)) },
                    vocalLane: lane
                )
            }), config: config)
        }
        func shown(_ render: KaraokeRender) async throws -> Double {
            let both = try await ink(render, at: 3.95)
            var parts = 0
            for event in render.events where event.startMs <= 3_950 && event.endMs > 3_950 {
                var one = render
                one.events = [event]
                parts += try await ink(one, at: 3.95)
            }
            return Double(both) / Double(max(1, parts))
        }
        let apart = try await shown(duet(["Vocalist A", "Vocalist B"])), before = try await shown(duet([nil, nil]))
        #expect(apart > 0.985, "\(apart)")
        #expect(before < apart - 0.05, "Without lanes the Japanese texts are at one place: \(before)")
    }

    // MARK: The restored page

    @Test("What someone opened stays open when the saved page arrives a moment later")
    func restore() throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let shown = model.karaokeCues.trackList.selection
        var state = ZGMFXKaraokeState(rawLyrics: "sora", songStartMs: 0, songEndMs: 4_000)
        state.document = KaraokeDocument(lines: [line(0, 1_000, 2_000)])
        model.applyKaraokeState(state)
        #expect(model.karaokeCues.trackList.selection == shown && model.karaokeLyricsText == "sora" && model.karaokeDocument == state.document)
        // Another page over one with lyrics is another song.
        model.applyKaraokeState(state)
        #expect(model.karaokeCues.trackList.selection != shown)
        // Songs that have an ID keep theirs.
        let other = try Bench()
        defer { other.close() }
        let songs = [KaraokeSongTrack(rawLyrics: "a"), KaraokeSongTrack(kind: .ending, rawLyrics: "b")]
        other.model.applyKaraokeState(.init(rawLyrics: "", songStartMs: 0, songEndMs: 0, tracks: songs, activeTrackID: songs[1].id))
        #expect(other.model.karaokeCues.trackList.selection == songs[1].id && other.model.karaokeLyricsText == "b")
    }
}
