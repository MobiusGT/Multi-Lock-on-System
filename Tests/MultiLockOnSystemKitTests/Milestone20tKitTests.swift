import Foundation
@testable import MultiLockOnSystemKit
import Testing

struct Milestone20tKitTests {
    private func line(_ text: String, index: Int = 0) -> KaraokeLine {
        KaraokeLine(index: index, startMs: index * 2_000, endMs: index * 2_000 + 1_000, text: text, romaji: text,
                    syllables: [.init(text: text, romaji: text, durationCs: 100)])
    }

    @Test func latinTimingAndRestingLanes() throws {
        var dash = line("cho-dai"), shout = line("OH MY GOD!!", index: 1)
        dash.syllables = [.init(text: "cho", romaji: "cho", durationCs: 50), .init(text: "-", romaji: "-", moraCount: 0),
                          .init(text: "dai", romaji: "dai", durationCs: 50)]
        shout.syllables = [.init(text: "OH", romaji: "OH", durationCs: 30), .init(text: " ", romaji: "", moraCount: 0),
                           .init(text: "MY", romaji: "MY", durationCs: 30, spaceBefore: true), .init(text: " ", romaji: "", moraCount: 0),
                           .init(text: "GOD", romaji: "GOD", durationCs: 40, spaceBefore: true),
                           .init(text: "!", romaji: "!", moraCount: 0), .init(text: "!", romaji: "!", moraCount: 0)]
        shout.japanese = "oh  My  god!!"
        let document = KaraokeDocument(lines: [dash, shout])
        let events = KaraokeEngine.render(document).events
        #expect(events.map(\.style) == ["Karaoke-Romaji", "Karaoke-Romaji"])
        let visible = events.map { $0.rawText.replacing(/\{[^}]*\}/, with: "") }
        #expect(visible == ["cho-dai", "OH MY GOD!!"])
        for line in document.lines {
            let resting = KaraokeEngine.restingScript(for: line).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
            #expect(resting.count == 1 && resting.first?.contains("Karaoke-Romaji") == true)
        }
        var config = KaraokeRenderConfig()
        config.showRomaji = false
        #expect(KaraokeEngine.render(document, config: config).events.map(\.style) == ["Karaoke-Japanese", "Karaoke-Japanese"])
    }

    @Test(arguments: ["あ", "ア", "漢", "ｶ", "different"])
    func bilingualAndDifferentTextStay(_ text: String) {
        var second = line(text, index: 1)
        if text == "different" { second.romaji = "other" }
        let solo = KaraokeEngine.render(KaraokeDocument(lines: [second]))
        let mixed = KaraokeEngine.render(KaraokeDocument(lines: [line("hello"), second]))
        #expect(solo.events.count == 2)
        #expect(mixed.events.filter { $0.startMs == second.startMs } == solo.events)
    }

    @Test(arguments: [0.25, 0.29, 0.30, 0.32, 0.49, 0.50])
    func singingConfidenceBoundary(_ score: Double) {
        let result = WorkerAlignKaraokeSyllablesResult(model: "mock", syllables: [
            .init(index: 0, text: "ku", startSeconds: 1, endSeconds: 2, confidence: score)
        ])
        #expect(KaraokeAlignmentQualityPolicy.minimumMeanConfidence == 0.25)
        #expect(KaraokeAlignmentQualityPolicy.rejectionReason(for: result, durations: [100]) == nil)
        let report = KaraokeTimingReviewEngine.evaluateAlignment(result: result, durations: [100], wordGroups: [[0]])
        #expect(report.isSuspect == (score < 0.30))
    }

    @Test func videoCanGrowOnBothAxes() {
        let solver = KaraokeStageSolver(aspectRatio: 16.0 / 9, maxVideoHeight: 288, emptyHeight: 240, minToolsWidth: 272)
        for divider in [KaraokeStageSolver.Divider.side, .height] {
            #expect(solver.resizedHeight(moving: divider, by: 2_000, in: 1_920) == 760)
            var limited = solver
            limited.maxVideoHeight = solver.resizedHeight(moving: divider, by: 2_000, in: 1_600)
            let layout = limited.layout(width: 1_600)
            #expect(layout.video.height > 540 && layout.tools.width >= 272 && layout.tools.maxX == 1_600)
        }
    }

    @Test func restoringProjectAsCopyRemapsEverySong() throws {
        let ids = [UUID(), UUID()]
        let tracks = ids.enumerated().map { index, id in
            KaraokeSongTrack(kind: index == 0 ? .opening : .ending, cueLinks: [
                KaraokeCueLink(cues: [id], startMs: 0, endMs: 1_000, lyric: "sky", lane: .romaji)
            ])
        }
        let state = ZGMFXKaraokeState(rawLyrics: "", songStartMs: 0, songEndMs: 1_000, cueLinks: tracks[1].cueLinks,
                                      tracks: tracks, activeTrackID: tracks[1].id)
        let data = try JSONEncoder().encode(ProjectArchiveStateSnapshot(karaokeState: state))
        var snapshot = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: data)
        var mapping = ProjectArchiveEngine.CueMap(remapping: true)
        mapping.update(&snapshot, project: UUID(), preset: nil, session: nil)
        let copy = try #require(snapshot.karaokeState)
        let copied = try #require(copy.tracks)
        #expect(copy.cueLinks == copied[1].cueLinks)
        #expect(copy.activeTrackID == copied[1].id)
        let remapped = copied.flatMap { $0.cueLinks?.first?.cues ?? [] }
        #expect(Set(remapped).count == 2 && Set(remapped).isDisjoint(with: ids))
    }

    @Test func onlyRenderedSongsGetNamesAndStyles() {
        let doc = KaraokeDocument(lines: [line("Karaoke-Romaji")])
        var first = KaraokeSongTrack(document: doc)
        first.renderConfig.glowColorHex = "#112233"
        first.renderConfig.glowSize = 2
        var hidden = KaraokeSongTrack(kind: .ending, document: doc)
        hidden.renderConfig.showRomaji = false
        hidden.renderConfig.showJapanese = false
        #expect(KaraokeEngine.render([hidden, first]) == KaraokeEngine.render(doc, config: first.renderConfig))
        var next = KaraokeSongTrack(kind: .opening, label: "x,y", document: doc)
        next.renderConfig.romajiFontName = "Karaoke-Test"
        let output = KaraokeEngine.render([first, next, hidden])
        #expect(output.events.contains { $0.style == "Karaoke-OP1-Romaji-Glow" })
        #expect(output.styleLines.contains { $0.hasPrefix("Style: Karaoke-OP2-Romaji,Karaoke-Test,") })
        #expect(output.events.allSatisfy { $0.rawText.contains("Karaoke-Romaji") })
    }
}
