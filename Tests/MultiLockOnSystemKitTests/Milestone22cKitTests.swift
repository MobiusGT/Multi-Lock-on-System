import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("22c Acoustic bounds and Sung Readings")
struct Milestone22cKitTests {
    @Test func spanCompatibility() throws {
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(WorkerKaraokeSyllableSpan.self, from: Data(#"{"text":"a","startCs":10,"endCs":20}"#.utf8))
        #expect(legacy.startSeconds == 0.1 && legacy.endSeconds == 0.2)
        #expect(legacy.boundaryClamped == nil && legacy.rawStartSeconds == nil && legacy.rawEndSeconds == nil)
        let json = #"{"text":"a","startSeconds":1,"endSeconds":1,"rawStartSeconds":0.92,"rawEndSeconds":0.96,"boundaryClamped":"beforeStart"}"#
        let span = try decoder.decode(WorkerKaraokeSyllableSpan.self, from: Data(json.utf8))
        #expect(span.rawStartSeconds == 0.92 && span.rawEndSeconds == 0.96 && span.boundaryClamped == "beforeStart")
        let encoded = try JSONEncoder().encode(span)
        #expect(try decoder.decode(WorkerKaraokeSyllableSpan.self, from: encoded) == span)
    }

    @Test func actionableNotes() {
        let result = WorkerAlignKaraokeSyllablesResult(model: "mms", syllables: [
            .init(text: "ki", startSeconds: 1, endSeconds: 1, confidence: 0.9,
                  rawStartSeconds: 0.92, rawEndSeconds: 0.98, boundaryClamped: "beforeStart"),
            .init(text: "100", startSeconds: 1, endSeconds: 1, confidence: 0),
            .init(text: "no", startSeconds: 1, endSeconds: 2, confidence: 0.9),
            .init(text: "ku", startSeconds: 2, endSeconds: 2, confidence: 0.8,
                  rawStartSeconds: 2.01, rawEndSeconds: 2.1001, boundaryClamped: "afterEnd")
        ])
        let diagnostic = KaraokeTimingReviewEngine.evaluateAlignment(result: result, durations: [0, 0, 100, 0], wordGroups: [])
        #expect(diagnostic.hasBoundaryShift)
        #expect(diagnostic.suggestedStartShiftMs == -80 && diagnostic.suggestedEndShiftMs == 110)
        #expect(diagnostic.detail.contains("First syllable started ~80 ms before cue start"))
        #expect(diagnostic.detail.contains("Last syllable finished ~110 ms after cue end"))
        #expect(diagnostic.detail.contains("Syllable “100” contains digits — set a Sung Reading"))
        #expect(!diagnostic.detail.contains("collapsed to zero"))
    }

    @Test func farthestEdgeWinsWithCapAndUnknownCollapsesStayVisible() {
        let result = WorkerAlignKaraokeSyllablesResult(model: "mms", syllables: [
            .init(text: "a", startSeconds: 1, endSeconds: 1, rawStartSeconds: 0.5, rawEndSeconds: 0.6, boundaryClamped: "beforeStart"),
            .init(text: "i", startSeconds: 1, endSeconds: 1, rawStartSeconds: 0.9, rawEndSeconds: 1, boundaryClamped: "beforeStart"),
            .init(text: "u", startSeconds: 1, endSeconds: 1),
            .init(text: "3", startSeconds: 1, endSeconds: 2, confidence: 0.7),
            .init(text: "e", startSeconds: 2, endSeconds: 2, rawStartSeconds: 2, rawEndSeconds: 2.5, boundaryClamped: "afterEnd")
        ])
        let diagnostic = KaraokeTimingReviewEngine.evaluateAlignment(result: result, durations: [0, 0, 0, 100, 0], wordGroups: [])
        #expect(diagnostic.suggestedStartShiftMs == -350 && diagnostic.suggestedEndShiftMs == 350)
        #expect(diagnostic.detail.contains("1 syllable collapsed to zero duration"))
        #expect(!diagnostic.detail.contains("digits"))
    }

    @Test func readingRoundTripAndExportParity() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        var syllable = KaraokeSyllable(text: "百", romaji: "hyaku", durationCs: 100, rubyIndex: 0)
        let old = try encoder.encode(syllable)
        #expect(!String(decoding: old, as: UTF8.self).contains("sungReading"))
        #expect(try decoder.decode(KaraokeSyllable.self, from: old).alignmentText == "hyaku")
        let blank = #"{"text":"3","romaji":"","moraCount":1,"durationCs":0,"spaceBefore":false,"sungReading":"  "}"#
        let decoded = try decoder.decode(KaraokeSyllable.self, from: Data(blank.utf8))
        #expect(decoded.sungReading == nil && decoded.alignmentText == "3")
        var document = KaraokeDocument(lines: [
            KaraokeLine(index: 0, startMs: 0, endMs: 1000, text: "百", romaji: "hyaku", syllables: [syllable],
                        rubySpans: [.init(base: "百", reading: "ひゃく", firstSyllable: 0, syllableCount: 1)])
        ])
        let baseline = KaraokeEngine.render(document)
        syllable.sungReading = "  one hundred\n"
        document.lines[0].syllables[0] = syllable
        let restored = try decoder.decode(KaraokeDocument.self, from: encoder.encode(document))
        #expect(restored == document)
        #expect(restored.lines[0].syllables[0].alignmentText == "one hundred")
        let rendered = KaraokeEngine.render(restored)
        #expect(rendered == baseline)
        #expect(Data(KaraokeEngine.script(rendered, title: "Test").utf8) == Data(KaraokeEngine.script(baseline, title: "Test").utf8))
        syllable.sungReading = " \n"
        #expect(syllable.sungReading == nil)
        #expect(!String(decoding: try encoder.encode(syllable), as: UTF8.self).contains("sungReading"))
    }
}
