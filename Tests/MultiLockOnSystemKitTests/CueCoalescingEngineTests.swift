import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Cue coalescing")
struct CueCoalescingEngineTests {
    /// Consecutive cues of 400 ms with `gap` ms between them.
    private func cues(_ texts: [String], gap: Int = 0, zone: ZoneKind = .bottom) -> [CoalescingCue] {
        texts.enumerated().map { index, text in
            let start = 1_000 + index * (400 + gap)
            return CoalescingCue(startMs: start, endMs: start + 400, zone: zone, text: text)
        }
    }

    @Test("A line split by a noise character becomes one cue over the full time")
    func noiseSplit() throws {
        let split = cues(["Hello there.", "Hello there. *", "Hello there."], gap: 42)
        let combined = try #require(CueCoalescingEngine.automaticCombinations(in: split).first)
        #expect(combined.ids == split.map(\.id))
        #expect(combined.text == "Hello there.")
        #expect(combined.startMs == 1_000 && combined.endMs == split[2].endMs)
        #expect(CueCoalescingEngine.automaticCombinations(in: split).count == 1)
    }

    @Test("A stray letter does not split a short line either", arguments: [
        (["Hey.", "Hey. i", "Hey."], "Hey."), (["No!", "No! l"], "No!"), (["l Yes.", "Yes."], "Yes."), (["What?\nI", "What?"], "What?"),
    ])
    func strayLetter(texts: [String], result: String) {
        let combined = CueCoalescingEngine.automaticCombinations(in: cues(texts, gap: 42))
        #expect(combined.map(\.text) == [result] && combined.first?.ids.count == texts.count)
    }

    @Test("Eight karaoke entries for one lyric become one clean cue", arguments: [
        // The highlight disturbs a letter here and there.
        ["Taiyou no kizu", "Taiyou no kizu", "Ta1you no kizu", "Taiyou no kizu", "Taiyou no k1zu", "Taiyou no kizu |", "Taiyou no kizu", "Taiyou no kizu"],
        // The line appears syllable by syllable.
        ["Tai", "Taiyou", "Taiyou no", "Taiyou no ki", "Taiyou no kizu", "Taiyou no kizu", "Taiyou no kizu", "Taiyou no kizu"],
        // The highlighted part cannot be read.
        ["Taiyou no kizu", "iyou no kizu", "you no kizu", "no kizu", "no kizu", "kizu", "zu", "zu"],
    ])
    func karaokeBurst(entries: [String]) throws {
        let burst = cues(entries)
        let combined = CueCoalescingEngine.automaticCombinations(in: burst)
        #expect(combined.count == 1)
        #expect(combined.first?.text == "Taiyou no kizu")
        #expect(combined.first?.startMs == 1_000 && combined.first?.endMs == burst[7].endMs)
        #expect(CueCoalescingEngine.nearDuplicates(in: burst).isEmpty)
    }

    @Test("Distinct lines in a row are never combined on their own", arguments: [
        ["Right now, don't be in a hurry?", "Take it easy.", "We have all day."],
        ["Wait.", "Wait for me!"], ["No.", "No, no.", "No, no, no!"], ["Yes.", "No."], ["Go!", "Go home!"],
        ["Unit 01 is ready.", "Unit 02 is ready."], ["Is he here?", "Is she here?"], ["You can do it.", "You can't do it."],
        ["Turn left now.", "Turn right now."], ["Hey.", "Hey, wait up!"], ["03", "04"], ["What?", "That?"],
        ["Plan A.", "Plan B."], ["Meet me in room B2.", "Meet me in room B3."], ["1st place goes to him!", "2nd place goes to him!"],
        ["Wait!", "Wait! I can't."], ["I love you", "Love you"],
    ])
    func distinctLines(texts: [String]) {
        #expect(CueCoalescingEngine.automaticCombinations(in: cues(texts)).isEmpty)
        #expect(CueCoalescingEngine.nearDuplicates(in: cues(texts)).isEmpty)
    }

    @Test("Gaps, zones and protected cues keep equal text apart")
    func barriers() {
        let text = ["Hello there.", "Hello there."]
        #expect(CueCoalescingEngine.automaticCombinations(in: cues(text, gap: 350)).count == 1)
        #expect(CueCoalescingEngine.automaticCombinations(in: cues(text, gap: 351)).isEmpty)
        var zones = cues(text)
        zones[1].zone = .top
        #expect(CueCoalescingEngine.automaticCombinations(in: zones).isEmpty)
        var locked = cues(["Hello there.", "Hello there.", "Hello there.", "Hello there."])
        locked[1].canCombine = false
        let combined = CueCoalescingEngine.automaticCombinations(in: locked)
        #expect(combined.map(\.ids) == [[locked[2].id, locked[3].id]], "Nothing joins or crosses a locked cue")
    }

    @Test("Borderline pairs are reported for review instead of combined")
    func nearDuplicates() throws {
        let pair = cues(["The harbor is closed", "The harbour ls elosad", "Nothing alike follows"])
        #expect(CueCoalescingEngine.automaticCombinations(in: pair).isEmpty)
        let found = CueCoalescingEngine.nearDuplicates(in: pair)
        #expect(found.map(\.ids) == [[pair[0].id, pair[1].id]])
        #expect(found.first?.startMs == 1_000 && found.first?.endMs == pair[1].endMs)
        #expect(CueCoalescingEngine.nearDuplicates(in: cues(["Hello there.", "Hello there. *"])).isEmpty, "Already automatic")
    }

    @Test("Combining by hand keeps a repeated line once and joins distinct lines", arguments: [
        (["Hello", "Hello"], "Hello"), (["Hello there. *", "Hello there."], "Hello there."),
        (["Taiyou no", "Taiyou no kizu"], "Taiyou no kizu"),
        (["Right now, don't be in a hurry?", "take it easy."], "Right now, don't be in a hurry?\ntake it easy."),
        (["Wait.", "Wait for me!"], "Wait.\nWait for me!"), (["Unit 01.", "Unit 02."], "Unit 01.\nUnit 02."),
        (["Hello there.", "", "Hello there.", "Who are you?"], "Hello there.\nWho are you?"), (["", ""], ""),
        (["Tai", "Taiyou", "Taiyou no kizu"], "Taiyou no kizu"), (["I", "Hello there.", "- *"], "Hello there."),
    ])
    func manualCombine(texts: [String], result: String) throws {
        let selected = cues(texts, gap: 900)
        let combined = try #require(CueCoalescingEngine.combine(selected.reversed()))
        #expect(combined.text == result)
        #expect(combined.ids == selected.map(\.id))
        #expect(combined.startMs == 1_000 && combined.endMs == selected.last?.endMs)
        #expect(CueCoalescingEngine.combine([selected[0]]) == nil)
    }

    @Test("Only unlocked cues that follow each other in one zone can be combined by hand")
    func combineIssues() {
        var lines = cues(["One.", "Two.", "Three."], gap: 5_000)
        var sign = CoalescingCue(startMs: lines[0].endMs + 100, endMs: lines[0].endMs + 900, zone: .top, text: "SIGN")
        func issue(_ indices: Int...) -> CueCoalescingEngine.CombineIssue? {
            CueCoalescingEngine.issue(combining: Set(indices.map { lines[$0].id }), in: [sign] + lines.reversed())
        }
        #expect(issue(0, 1) == nil, "A cue in the other zone does not separate them")
        #expect(issue(0, 1, 2) == nil)
        #expect(issue(0, 2) == .apart)
        #expect(CueCoalescingEngine.issue(combining: [lines[0].id, sign.id], in: [sign] + lines) == .apart)
        #expect(CueCoalescingEngine.issue(combining: [lines[0].id, UUID()], in: lines) == .apart)
        #expect(CueCoalescingEngine.next(after: lines[0].id, in: [sign] + lines.reversed()) == lines[1].id)
        #expect(CueCoalescingEngine.next(after: lines[2].id, in: lines) == nil)
        sign.zone = .bottom
        #expect(issue(0, 1) == .apart)
        sign.zone = .top
        lines[1].canCombine = false
        #expect(issue(0, 1) == .locked)
        #expect(issue(0, 2) == .apart)
    }

    @Test("Review offers repeats that nobody has combined yet together with near-duplicates")
    func suggestions() {
        let lines = cues(["The harbor is closed", "The harbour ls elosad", "Hello there.", "Hello there.", "Goodbye."])
        let found = CueCoalescingEngine.suggestions(in: lines)
        #expect(found.map(\.ids) == [[lines[0].id, lines[1].id], [lines[2].id, lines[3].id]])
        #expect(found.last?.text == "Hello there.")
    }

    @Test("Combined Stage 1 cues keep the first cue and every reading of the full line")
    func stage1Cues() throws {
        func cue(_ text: String, _ start: Int, _ end: Int, clipped: Set<CropEdge> = []) -> ClusteredCue {
            var cue = ClusteredCue(
                startMs: start, endMs: end, startBracketLowMs: start - 40, endBracketHighMs: end + 40, representativeText: text,
                confidence: 0.9, sampleTimestampsMs: [start], clippedEdges: clipped,
                readings: [Stage1FrameSample(frameIndex: 0, timestampMs: start, rawText: text)]
            )
            cue.hasExactTimes = true
            return cue
        }
        let lyric = [cue("Tai", 1_000, 1_400), cue("Taiyou no", 1_400, 1_900), cue("Taiyou no kizu", 1_900, 4_000, clipped: [.left])]
        let next = cue("Something else entirely", 4_100, 5_000)
        let combined = CueCoalescingEngine.combined(lyric + [next])
        #expect(combined.count == 2 && combined.last == next)
        let first = try #require(combined.first)
        #expect(first.id == lyric[0].id && first.representativeText == "Taiyou no kizu")
        #expect(first.startMs == 1_000 && first.endMs == 4_000 && first.startBracketLowMs == 960 && first.endBracketHighMs == 4_040)
        #expect(first.sampleTimestampsMs == [1_000, 1_400, 1_900] && first.clippedEdges == [.left] && first.hasExactTimes)
        #expect(first.readings.map(\.rawText) == ["Taiyou no kizu"], "Partial readings must not vote on the text")
        #expect(first.completeTextMs == 1_900..<4_000, "The image is taken while the whole line shows")
    }

    @Test("The cleanest text is the one most readings agree on")
    func cleanestText() {
        func cleanest(_ texts: [(String, Double)]) -> String {
            CueCoalescingEngine.cleanestText(texts.map { (text: $0.0, weight: $0.1) })
        }
        #expect(cleanest([("Store room 03", 1), ("StDfE room 03", 0.5), ("Store room 03", 1), ("Store r00m 03 =", 1)]) == "Store room 03")
        #expect(cleanest([("Hello there. *", 1), ("Hello there.", 1)]) == "Hello there.")
        #expect(cleanest([("StDfE room 03", 1), ("Store room 03", 0.9)]) == "Store room 03")
        #expect(cleanest([("The harbour ls elosad", 1), ("The harbor is closed", 1)]) == "The harbor is closed")
        #expect(cleanest([("x=WJ", 5), ("Hey.", 0.4)]) == "Hey.")
        #expect(cleanest([]) == "")
    }

    @Test("Hundreds of different readings of one long line are voted on quickly")
    func manyReadings() {
        let line = "The lanterns drift along the river tonight"
        let readings = (0..<900).map { index -> (text: String, weight: Double) in
            guard index % 3 > 0 else { return (line, 0.9) }
            var letters = Array(line)
            letters[index * 7 % letters.count] = Character(UnicodeScalar(97 + index % 26)!)
            letters[index * 11 % letters.count] = Character(UnicodeScalar(65 + index % 26)!)
            return (String(letters), 0.4)
        }
        var best = ""
        let time = ContinuousClock().measure { best = CueCoalescingEngine.cleanestText(readings) }
        #expect(best == line)
        // Comparing all 600 with each other takes minutes in a debug build.
        #expect(time < .seconds(5))
    }
}
