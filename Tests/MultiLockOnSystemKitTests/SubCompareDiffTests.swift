import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Sub Compare two-tier diff")
struct SubCompareDiffTests {
    /// The line with [exact differences] in square brackets and the (rest of a changed word) in round ones.
    private func marked(_ segments: [SubCompareDiffSegment]) -> String {
        var result = ""
        var closing = ""
        for segment in segments {
            for character in segment.text {
                // The view never marks a space that both lines have.
                let isPlain = segment.isExact == nil || (segment.isExact == false && character.isWhitespace)
                let brackets = isPlain ? ("", "") : (segment.isExact == true ? ("[", "]") : ("(", ")"))
                if brackets.1 != closing {
                    result += closing + brackets.0
                    closing = brackets.1
                }
                result.append(character)
            }
        }
        return result + closing
    }

    private func compare(_ a: String, _ b: String, ignoringNoise: Bool = false) throws -> [String] {
        let diff = SubCompareWordDiff.compare([0: a, 1: b], anchorSlot: 0, ignorePunctuationAndCasingNoise: ignoringNoise)
        return try [marked(#require(diff[0])), marked(#require(diff[1]))]
    }

    @Test("Exact characters stand apart from the rest of a changed word", arguments: [
        ("Fight", "fight", "[F](ight)", "[f](ight)"),
        ("You are. Kagariya Momiji-San from Class 1-4", "You are. Kagariya Monii-San from Glass 1-4",
         "You are. Kagariya (Mo)[m](i)[j](i)-San from [C](lass) 1-4",
         "You are. Kagariya (Mo)[n](ii)-San from [G](lass) 1-4"),
        // Letters that OCR mixes up.
        ("It is modern.", "lt is modem.", "[I](t) is (mode)[rn].", "[l](t) is (mode)[m]."),
        ("目標を狙い撃つ！", "標的を狙い撃て！", "[目](標を狙い撃)[つ]！", "(標)[的](を狙い撃)[て]！"),
        // A line break in another place is not a difference.
        ("Stand by.\nFight on.", "Stand by. fight on.", "Stand by.\n[F](ight) on.", "Stand by. [f](ight) on."),
    ])
    func changedWords(a: String, b: String, markedA: String, markedB: String) throws {
        #expect(try compare(a, b) == [markedA, markedB])
    }

    @Test("Added, removed and unrelated text is exact as a whole", arguments: [
        ("Hold the big red door.", "Hold the door.", "Hold the [big] [red] door.", "Hold the door."),
        ("Ready.", "Are you ready.", "[R](eady).", "[Are] [you] [r](eady)."),
        ("What.", "What?", "What[.]", "What[?]"),
        ("Wait, Rin!", "Wait Rin", "Wait[,] Rin[!]", "Wait Rin"),
        ("The combat zone", "The battle zone", "The [combat] zone", "The [battle] zone"),
        ("", "Fire!", "", "[Fire!]"),
    ])
    func wholeWords(a: String, b: String, markedA: String, markedB: String) throws {
        #expect(try compare(a, b) == [markedA, markedB])
    }

    @Test("A split word is compared with the joined one", arguments: [
        ("I can not go", "I cannot go", "I (can)[ ](not) go", "I (cannot) go"),
        ("Don't move", "Dont move", "(Don)['](t) move", "(Dont) move"),
        ("The re you are", "There he goes", "(The)[ ](re) [you] [are]", "(There) [he] [goes]"),
    ])
    func splitWords(a: String, b: String, markedA: String, markedB: String) throws {
        #expect(try compare(a, b) == [markedA, markedB])
        #expect(try compare(b, a) == [markedB, markedA])
    }

    @Test("Ignoring punctuation and casing leaves the letters that really changed", arguments: [
        ("Fight!", "fight.", "Fight!", "fight."),
        ("MOMIJI-San, wait", "monii-san wait", "(MO)[M](I)[J](I)-(San), wait", "(mo)[n](ii)-(san) wait"),
        ("I can not go.", "I cannot GO", "I (can)[ ](not) go.", "I (cannot) GO"),
    ])
    func ignoringNoise(a: String, b: String, markedA: String, markedB: String) throws {
        #expect(try compare(a, b, ignoringNoise: true) == [markedA, markedB])
    }

    @Test("Every segment keeps its kind, and only changed text says whether it is exact")
    func segmentKinds() {
        let diff = SubCompareWordDiff.compare([0: "Fight now", 1: "fight right now"], anchorSlot: 0)
        #expect(diff[0] == [
            .init(kind: .removed, text: "F", isExact: true),
            .init(kind: .removed, text: "ight ", isExact: false),
            .init(kind: .unchanged, text: "now"),
        ])
        #expect(diff[1] == [
            .init(kind: .changed, text: "f", isExact: true),
            .init(kind: .changed, text: "ight ", isExact: false),
            .init(kind: .changed, text: "right", isExact: true),
            .init(kind: .changed, text: " ", isExact: false),
            .init(kind: .unchanged, text: "now"),
        ])
    }

    @Test("The anchor marks what differs in any other track")
    func anchorUnion() throws {
        let diff = SubCompareWordDiff.compare([0: "Glass 4", 1: "Class 4", 2: "Class 5"], anchorSlot: 1)
        #expect(try marked(#require(diff[0])) == "[G](lass) 4")
        #expect(try marked(#require(diff[1])) == "[C](lass) [4]")
        #expect(try marked(#require(diff[2])) == "Class [5]")
    }

    @Test("No text is lost, and without the exact characters both lines read the same", arguments: [false, true])
    func invariants(ignoringNoise: Bool) throws {
        let words = ["Class", "Glass", "Momiji", "Monii", "can", "not", "cannot", "don't", "dont", "It", "lt", "a", "an",
                     "Fight", "fight", "目標を", "標的を", "e\u{301}", "👨‍👩‍👧", "…"]
        let gaps = [" ", " ", " ", "\n", "  ", ", ", ". ", "-", "? "]
        var random = SeededRandom()
        for _ in 0..<400 {
            let texts = (0..<2).map { _ in
                (0..<Int.random(in: 0...8, using: &random)).map { _ in
                    words.randomElement(using: &random)! + gaps.randomElement(using: &random)!
                }.joined()
            }
            let diff = SubCompareWordDiff.compare([0: texts[0], 1: texts[1]], anchorSlot: 0,
                                                  ignorePunctuationAndCasingNoise: ignoringNoise)
            let lines = try [#require(diff[0]), #require(diff[1])]
            #expect(lines.map { $0.map(\.text).joined() } == texts.map(SubCompareWordDiff.normalized))
            #expect(lines.joined().allSatisfy { ($0.kind == .unchanged) == ($0.isExact == nil) })
            let left = lines.map { line in
                let text = line.filter { $0.isExact != true }.map(\.text).joined()
                return (ignoringNoise ? SubCompareWordDiff.noiseKey(text) : text).filter { !$0.isWhitespace }
            }
            #expect(left[0] == left[1], "\(texts)")
        }
    }

    @Test("A passage of hundreds of characters keeps whole-word marks")
    func longPassage() throws {
        let long = String(repeating: "x", count: 400)
        #expect(try compare(long + "a", long + "b") == ["(\(long))[a]", "(\(long))[b]"])
        let longer = String(repeating: "x", count: 600)
        #expect(try compare(longer + "a", longer + "b") == ["[\(longer)a]", "[\(longer)b]"])
    }

    @Test("Only the digits of a time that differ are exact", arguments: [
        ("00:08:53.030", ["00:08:53.125"], "(00:08:53.)[030]"),
        ("00:08:53.125", ["00:08:53.030"], "(00:08:53.)[125]"),
        ("00:08:53.030", ["00:08:53.130"], "(00:08:53.)[0](30)"),
        ("00:08:53.030", ["00:08:53.125", "00:08:54.030"], "(00:08:5)[3](.)[030]"),
        ("100:00:00.000", ["99:59:59.000"], "[100](:)[00](:)[00](.000)"),
        ("00:08:53.030", ["00:08:53.030"], "00:08:53.030"),
        ("00:08:53.030", [], "00:08:53.030"),
    ])
    func times(time: String, others: [String], expected: String) {
        #expect(marked(SubCompareWordDiff.compareTime(time, to: others)) == expected)
    }

    @Test("Start and end match on their own within 50 ms and keep the other track's times")
    func timestampMatch() {
        func cell(_ startMs: Int, _ endMs: Int) -> SubCompareTrackCell {
            SubCompareTrackCell(trackID: UUID(), slotIndex: 0, cueIndices: [1], startMs: startMs, endMs: endMs, text: "")
        }
        let match = SubCompareTimestampMatch(cell: cell(533_030, 535_000), baseline: cell(533_080, 535_051))
        #expect(match.startMatches)
        #expect(!match.endMatches)
        #expect(match.baselineStartMs == 533_080)
        #expect(match.baselineEndMs == 535_051)
    }

    @Test("A row saved before character marks asks for a new diff, and gets the same words")
    func olderRows() throws {
        let tracks = ["You are from Class 1-4.", "You are from Glass 1-4."].enumerated().map { slot, text in
            SubCompareTrack(slotIndex: slot, label: "T\(slot + 1)",
                            cues: [SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: text)])
        }
        let row = try #require(SubCompareAligner.align(tracks: tracks, autoEstimateOffsets: false).rows.first)
        #expect(!row.needsCharacterDiff)

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = try #require(String(data: encoder.encode(row), encoding: .utf8))
        let older = json.replacing(/"isExact":(true|false),/, with: "")
        #expect(older != json)
        var restored = try JSONDecoder().decode(SubCompareRow.self, from: Data(older.utf8))
        #expect(restored.needsCharacterDiff)
        SubCompareAligner.updateDiff(&restored, anchorSlot: 0, trackCount: 2, ignorePunctuationAndCasingNoise: false)
        #expect(restored == row)
    }

    @Test("The older diff spans still get each changed word in one piece")
    func wholeWordDiff() {
        var cell = SubCompareTrackCell(trackID: UUID(), slotIndex: 1, cueIndices: [1], startMs: 0, endMs: 1_000, text: "Glass 1")
        cell.wordDiff = SubCompareWordDiff.compare([0: "Class 1", 1: cell.text], anchorSlot: 0)[1]
        #expect(cell.wholeWordDiff == [.init(kind: .changed, text: "Glass "), .init(kind: .unchanged, text: "1")])
        #expect(cell.diffSpans.map(\.text) == ["Glass ", "1"])
    }
}

/// The same lines on every run.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64 = 18

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
