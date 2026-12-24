import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("19e-2 Show noise rules")
struct ShowNoiseRulesTests {
    @Test("Readings that differ in case, width, spaces and punctuation are one text", arguments: [
        "tokyo mx", " TOKYO  MX. ", "ＴＯＫＹＯ ＭＸ", "TOKYOMX", "TOKYO\nMX",
    ])
    func normalizes(_ reading: String) {
        var rules = ShowNoiseRules([ShowNoiseRule(text: "TOKYO MX", zone: .top)])
        #expect(rules.match(reading, zone: .top)?.text == "TOKYO MX")
        let isAdded = rules.add(ShowNoiseRule(text: reading, zone: .top))
        #expect(!isAdded && rules.rules.count == 1)
        #expect(rules.match(reading, zone: .bottom) == nil)
        #expect(rules.match("\(reading) is on", zone: .top) == nil)
    }

    @Test("Japanese text matches too, and symbols alone are no rule")
    func scripts() {
        var rules = ShowNoiseRules([ShowNoiseRule(text: "日テレ", zone: .top)])
        #expect(rules.match("日 テレ", zone: .top) != nil && rules.match("日テレ４", zone: .top) == nil)
        let isAdded = rules.add(ShowNoiseRule(text: "♪ … 。", zone: .top))
        #expect(!isAdded)
        #expect(rules.match("♪", zone: .top) == nil && rules.match("", zone: .top) == nil)
    }

    @Test("Editing keeps each text once, and carryover adds what is missing")
    func edits() throws {
        let first = ShowNoiseRule(text: "TOKYO MX", zone: .top), second = ShowNoiseRule(text: "BS11", zone: .top)
        var rules = ShowNoiseRules([first, second])
        var edited = second
        edited.text = "tokyo mx"
        let takesDuplicate = rules.update(edited)
        edited.text = " "
        let takesBlank = rules.update(edited)
        #expect(!takesDuplicate && !takesBlank)
        edited.text = "BS 12"
        let isUpdated = rules.update(edited)
        #expect(isUpdated && rules.rules.map(\.text) == ["TOKYO MX", "BS 12"])
        rules.remove(first.id)
        let merged = rules.mergingCarryover(from: ShowNoiseRules([first, ShowNoiseRule(text: "bs12", zone: .top)]))
        #expect(merged.rules.map(\.text) == ["BS 12", "TOKYO MX"])
        #expect(try JSONDecoder().decode(ShowNoiseRules.self, from: JSONEncoder().encode(merged)).rules.map(\.id) == merged.rules.map(\.id))
        #expect(try JSONDecoder().decode(ShowNoiseRules.self, from: Data("{}".utf8)).isEmpty)
    }

    @Test("A snapshot without rules decodes, writes no key and keeps its hash")
    func snapshot() throws {
        func snapshot(_ noise: ShowNoiseRules?) -> ShowPresetSnapshot {
            ShowPresetSnapshot(
                sourceLanguage: "jpn", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone, exclusionMasks: [],
                styleSampleFilenames: [], timingRules: .default, glossaryEntries: [], showNoise: noise
            )
        }
        let old = snapshot(.empty), new = snapshot(ShowNoiseRules([ShowNoiseRule(text: "TOKYO MX", zone: .top)]))
        let json = try JSONEncoder().encode(old)
        #expect(!String(decoding: json, as: UTF8.self).contains("showNoise"))
        #expect(try JSONDecoder().decode(ShowPresetSnapshot.self, from: json).showNoise == nil)
        #expect(try JSONDecoder().decode(ShowPresetSnapshot.self, from: JSONEncoder().encode(new)).showNoise?.rules.count == 1)
        #expect(ShowPresetFingerprint.presetHash(snapshot: old) == ShowPresetFingerprint.presetHash(snapshot: new))
    }
}
