import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@MainActor
@Suite("22c Karaoke alignment recovery", .serialized)
struct Milestone22cAppTests {
    private let bleed = KaraokeLineAlignmentDiagnostic(
        reasons: [.collapsedSyllables], suggestedStartShiftMs: -350, suggestedEndShiftMs: 350
    )

    private func prepare(_ bench: Bench, linked: Bool = false) async throws -> KaraokeDocument {
        let model = bench.model
        try bench.writeSound()
        model.karaokeJobUID = bench.job.uid
        bench.cues[0].endMs = 2_900
        bench.cues[2].startMs = 4_080
        if linked {
            for cue in bench.cues { cue.song = SongTag(section: .op, isKaraoke: true) }
            try bench.container.mainContext.save()
            await model.readKaraokeCues()
            model.importKaraokeCues(try #require(model.karaokeCues.blocks.first), undoManager: nil)
        } else {
            model.karaokeLyricsText = bench.cues.map(\.editedText).joined(separator: "\n")
        }
        model.setKaraokeSongSpan(startMs: 500, endMs: 8_000)
        let lines = bench.cues.enumerated().map { index, cue in
            KaraokeLine(index: index, startMs: cue.startMs, endMs: cue.endMs, text: cue.editedText, romaji: cue.editedText,
                        syllables: cue.editedText.split(separator: " ").map {
                            KaraokeSyllable(text: String($0), romaji: String($0), durationCs: 40)
                        })
        }
        let document = KaraokeDocument(lines: lines)
        model.applyKaraokeDocument(document, mediaPath: nil)
        model.karaokeTimingReview.setKaraokeRunDiagnostics([0: bleed, 1: bleed])
        bench.undo.removeAllActions()
        return document
    }

    @Test(arguments: [true, false])
    func expandAndRetry(linked: Bool) async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let before = try await prepare(bench, linked: linked)
        let times = bench.times
        #expect(model.isKaraokeLineLinked(1) == linked)
        model.expandBoundsAndRetryKaraokeLine(1, launchOverride: try bench.worker(), undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.startMs == 2_900 && request.endMs == 4_080)
        #expect(request.lines == nil && request.wholeSong != true)
        let updated = try #require(model.karaokeLine(withIndex: 1))
        #expect(updated.startMs == 2_900 && updated.endMs == 4_080 && updated.timingSource == .aligned)
        #expect(bench.times[1] == (linked ? 2_900...4_080 : times[1]))
        #expect(model.karaokeTimingReview.karaokeDiagnostics[1] == nil)
        #expect(model.karaokeTimingReview.karaokeDiagnostics[0] == bleed)
        #expect(bench.undo.undoActionName == "Expand Bounds & Retry")
        bench.undo.undo()
        #expect(model.karaokeDocument == before && bench.times == times)
        #expect(!bench.undo.canUndo)
        bench.undo.redo()
        #expect(model.karaokeLine(withIndex: 1) == updated)
        #expect(bench.times[1] == (linked ? 2_900...4_080 : times[1]))
    }

    @Test func lockedCueIsSkippedByBothActions() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let before = try await prepare(bench, linked: true)
        bench.cues[1].cueLocks = .timing
        let worker = try bench.worker()
        model.expandBoundsAndRetryKaraokeLine(1, launchOverride: worker, undoManager: bench.undo)
        await bench.tools.finish()
        #expect(bench.requests().isEmpty && !bench.undo.canUndo)
        model.autoTimeKaraokeLines(fromLineIndex: 1, launchOverride: worker, undoManager: bench.undo)
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.startMs == 4_080 && request.lines == nil && request.wholeSong != true)
        #expect(model.karaokeLine(withIndex: 1) == before.lines[1])
        #expect(model.karaokeTimingReview.karaokeDiagnostics[1] == bleed)
        #expect(model.karaokeLine(withIndex: 2)?.timingSource == .aligned)
    }

    @Test(arguments: [nil, 2_900, 3_250] as [Int?])
    func partialAlignment(playhead: Int?) async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let before = try await prepare(bench)
        model.autoTimeKaraokeLines(
            fromLineIndex: playhead == nil ? 1 : nil, fromPlayheadMs: playhead,
            launchOverride: try bench.worker(), undoManager: bench.undo
        )
        await bench.tools.finish()
        let request = try #require(bench.requests().first)
        #expect(request.wholeSong == true && request.songEndMs == 8_000)
        #expect(request.songStartMs == (playhead ?? 3_000))
        #expect(request.lines?.map(\.text) == ["no mo", "ko e"])
        let updated = try #require(model.karaokeDocument)
        #expect(updated.lines[0] == before.lines[0])
        #expect(updated.lines[1].timingSource == .aligned && updated.lines[2].timingSource == .aligned)
        #expect(model.karaokeTimingReview.karaokeDiagnostics == [0: bleed])
        bench.undo.undo()
        #expect(model.karaokeDocument == before && !bench.undo.canUndo)
    }

    @Test func sungReadingIsAnIndependentEdit() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let before = try await prepare(bench)
        model.updateKaraokeSyllableSungReading(1, syllable: 1, reading: "  mou ", undoManager: bench.undo)
        let updated = try #require(model.karaokeLine(withIndex: 1))
        #expect(updated.romaji == before.lines[1].romaji && updated.syllables[1].romaji == "mo")
        #expect(SyllableRequest.songLine(updated, row: nil).syllables == ["no", "mou"])
        #expect(model.karaokeTimingReview.karaokeDiagnostics[1] == nil)
        bench.undo.undo()
        #expect(model.karaokeDocument == before && !bench.undo.canUndo)
        bench.undo.redo()
        model.updateKaraokeSyllableSungReading(1, syllable: 1, reading: "", undoManager: bench.undo)
        #expect(model.karaokeDocument == before)
    }

    @Test func resynthesisRetainsMatchingReadings() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let fresh = try await prepare(bench)
        model.updateKaraokeSyllableSungReading(1, syllable: 1, reading: "mou", undoManager: nil)
        try JSONEncoder().encode(fresh).write(to: bench.folder.appending(path: "fresh.json"))
        let synthesis = try bench.worker(before: """
        with open("fresh.json") as f:
            print(json.dumps(dict(protocolVersion=1, requestID=req["requestID"], command=req["command"],
                                  kind="result", karaokeResult=json.load(f))), flush=True)
        sys.exit(0)
        """)
        model.alignAndSynthesizeKaraoke(
            launchOverride: synthesis, syllableLaunchOverride: try bench.worker(), enforceReadiness: false
        )
        await model.karaokeTask?.value
        #expect(bench.requests().last?.lines?[1].syllables == ["no", "mou"])
        #expect(model.karaokeLine(withIndex: 1)?.syllables[1].sungReading == "mou")
    }

    @Test func failedExpansionLeavesEverythingInPlace() async throws {
        let bench = try Bench(), model = bench.model
        defer { bench.close() }
        let before = try await prepare(bench, linked: true)
        let times = bench.times
        model.expandBoundsAndRetryKaraokeLine(1, launchOverride: try bench.worker("unknown"), undoManager: bench.undo)
        await bench.tools.finish()
        #expect(bench.requests().count == 1)
        #expect(model.karaokeDocument == before && bench.times == times)
        #expect(model.karaokeTimingReview.karaokeDiagnostics[1] == bleed)
        #expect(!bench.undo.canUndo)
    }

    @Test func rejectedShortLineRetainsBoundaryEvidence() {
        let line = KaraokeLine(index: 0, startMs: 1000, endMs: 2000, text: "a i", romaji: "a i",
                               syllables: [.init(text: "a", romaji: "a"), .init(text: "i", romaji: "i")])
        let request = SyllableRequest.songLine(line, row: nil)
        let result = WorkerAlignKaraokeSyllablesResult(model: "mms", syllables: [
            .init(text: "a", startSeconds: 1, endSeconds: 1, confidence: 0.9,
                  rawStartSeconds: 0.92, rawEndSeconds: 0.98, boundaryClamped: "beforeStart"),
            .init(text: "i", startSeconds: 1, endSeconds: 1.8, confidence: 0.9)
        ])
        var batch = SyllableBatch()
        batch.record(result, for: request, line: .init(id: "0", startMs: 1000, endMs: 2000, text: line.text, syllables: request.syllables))
        #expect(batch.found.isEmpty && batch.rejected[.line(0)] != nil)
        #expect(batch.diagnostics[.line(0)]?.suggestedStartShiftMs == -80)
    }
}
