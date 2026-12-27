import Foundation
import MultiLockOnSystemKit
import Testing

/// All lines and names are written for these tests (CC0).
@Suite("21b (S-166) • Lines without an answer and Show Glossary readings")
struct Milestone21bKitTests {
    @Test("A segment is sent with its cue, and a result names the lines without an answer. Older results still decode")
    func protocolFields() throws {
        let input = WorkerSTTSegmentInput(id: "a", startMs: 0, endMs: 900, language: "jpn", text: "空へ", cueID: "op-1")
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        #expect(sent["cueID"] as? String == "op-1")

        func result(_ extra: String, segment: String = "") throws -> WorkerStage25EnrichResult {
            try JSONDecoder().decode(WorkerStage25EnrichResult.self, from: Data(#"""
            {"segments":[{"id":"a","startMs":0,"endMs":900,"language":"jpn","text":"空へ","romanized":"","englishTranslation":""\#(segment)}],
             "romanizerProvider":"disabled","translatorProvider":"localLLM","translatorModel":"m","batchesProcessed":1,"memoryReleased":true\#(extra)}
            """#.utf8))
        }
        let current = try result(#","missingLines":[{"id":"a","cueID":"op-1","startMs":0,"text":"空へ"}]"#, segment: #","cueID":"op-1""#)
        #expect(current.missingLines == [.init(id: "a", cueID: "op-1", startMs: 0, text: "空へ")] && current.segments[0].cueID == "op-1")
        let old = try result("")
        #expect(old.missingLines == nil && old.segments[0].cueID == nil)
    }

    @Test("The notice names up to five lines by time and text") func notice() {
        #expect(WorkerStage25MissingLine.notice(for: [], again: "Choose Ask Again") == nil)
        let one = WorkerStage25MissingLine(id: "1", startMs: 3_725_900, text: "空の上で\n待っている")
        #expect(WorkerStage25MissingLine.notice(for: [one], again: "Choose Ask Again")
            == "The model gave no valid answer for 1 line: 1:02:05 “空の上で 待っている”. What it left out stays empty. Choose Ask Again to ask only for this line again.")
        let many = (0..<8).map { WorkerStage25MissingLine(id: "\($0)", startMs: $0 * 1_000, text: String(repeating: "あ", count: 40)) }
        let text = WorkerStage25MissingLine.notice(for: many, again: "Choose Ask Again") ?? ""
        #expect(text.contains("8 lines: 0:00:00 “\(String(repeating: "あ", count: 30))…”") && text.contains("0:00:04") && !text.contains("0:00:05"))
        #expect(text.contains(" and 3 more. ") && text.hasSuffix("these lines again."))
    }

    @Test("Deterministic Local on Apple Intelligence reads known names as the Show Glossary says")
    func glossaryNames() throws {
        let names = AppleSubtitleText.glossaryReadings([
            .init(term: "朝霧 海斗", reading: "あさぎり かいと"),
            .init(term: "Hikaru Amano", reading: "天野 光"),
            .init(term: "Rooftop Observatory", reading: "屋上観測所", category: "Place"),
            .init(term: "Lily", reading: "百合"),
            .init(term: "零", reading: "ゼロ", category: "Organization"),
            .init(term: "Tokyo", reading: "東京", category: "Name"),
        ])
        #expect(names["朝霧海斗"] == "Asagiri Kaito" && names["朝霧"] == "Asagiri" && names["海斗"] == "Kaito")
        #expect(names["天野光"] == "Amano Hikaru" && names["光"] == "Hikaru", "cast lists write the given name first")
        #expect(names["屋上観測所"] == nil && names["百合"] == nil, "a translation is no reading")
        #expect(names["零"] == "Zero" && names["東京"] == "Toukyou")

        func read(_ text: String, _ names: [String: String]) throws -> String {
            try AppleSubtitleText.dictionaryReading(text, language: "jpn", names: names)
        }
        #expect(try read("零へ", names) == "Zero e")
        #expect(try read("光が見える", names).hasPrefix("Hikaru ga "))
        #expect(try read("光通信", names) == read("光通信", [:]), "a name inside a longer word stays that word")
        #expect(try read("東京へ", [:]) == "toukyou e")
        #expect(AppleSubtitleText.glossaryReadings([]).isEmpty)
    }

    @Test("The Romanizer help says what each choice costs, and the default stays") func help() {
        #expect(RomanizerEngine.deterministic.explanation.contains("Show Glossary for known names"))
        #expect(RomanizerEngine.llm.explanation.contains("Takes longer than Deterministic Local"))
        #expect(RomanizerEngine.allCases.map(\.rawValue) == ["deterministic", "llm", "disabled"])
    }
}
