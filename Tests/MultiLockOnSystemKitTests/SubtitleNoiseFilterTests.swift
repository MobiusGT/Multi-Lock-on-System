import Testing
@testable import MultiLockOnSystemKit

@Suite("OCR noise filter")
struct SubtitleNoiseFilterTests {
    @Test("Junk lines above and below real dialogue are removed", arguments: [
        ("x=WJ\n- *\nRight now, don't be in a hurry?\ntake it easy.", "Right now, don't be in a hurry?\ntake it easy."),
        ("= *\nTake it easy.\n~|", "Take it easy."),
        (".\nTake it easy.", "Take it easy."),
        ("Take it easy.\n-", "Take it easy."),
        ("l\nTake it easy.", "Take it easy."),
        ("Take it easy.\nI", "Take it easy."),
        ("lI\nTake it easy.\nxWJ", "Take it easy."),
        ("Hello there. *", "Hello there."),
        ("Hello there. |", "Hello there."),
    ])
    func stripsJunkLines(raw: String, clean: String) {
        #expect(SubtitleNoiseFilter.sanitized(raw) == clean)
        #expect(SubtitleNoiseFilter.sanitized(clean) == clean)
    }

    @Test("Valid short lines, numbers, speaker dashes and lyrics are kept exactly", arguments: [
        "No!", "Hey.", "- Wait!", "03", "- Hey!\n- What?", "I...", "W-Wait!", "Oh", "Eh?", "Hm.", "Shh!", "TV", "OK", "Go!", "3", "24/7",
        "50%", "$5", "...", "…", "?!", "!!", "♪", "♪ la la ♪", "* la la la *", "企画プロデューサー", "え", "何！？", "きみ\nThe wind", "A+", "I'll—",
        "* Nakama: friend", "*sigh*", "[Door opens]", "It was you and\nI", "Oh, I\nam so sorry", "Plan\nBravo", "x = 3", "1+1=2", "Mr.\nSmith",
        "kono te de\nwo tsukamu", "Taiyou no kizu", "Pfft.\nAs if.", "Привет", "¿Qué?", "No.\n7", "Hello~", "Okay ~", "{\\an8}I", ":)",
        "Look\nat\nme", "Ng.\nThat hurt.", "Il est là.", "DJ", "A?",
    ])
    func keepsValidText(text: String) {
        #expect(SubtitleNoiseFilter.sanitized(text) == text)
        #expect(!SubtitleNoiseFilter.isNoise(text))
    }

    @Test("Single letters, stray symbols and symbol soup alone are noise", arguments: [
        "I", "l", "o", "-", ".", "", " \n ", "|", "*", "x=WJ", "- *", "= *", "~|", "I\n.", "x=WJ\n- *", "•", "l|", "Il", "l.", "o,", "?", "!",
        "_", "\"", "^v", "r\nz",
    ])
    func dropsNoise(text: String) {
        #expect(SubtitleNoiseFilter.isNoise(text))
    }

    private func line(_ text: String, _ confidence: Double = 1, y: Double, height: Double = 0.38) -> RecognizedSubtitleLine {
        RecognizedSubtitleLine(text: text, confidence: confidence, box: NormalizedTextBox(x: 0.3, y: y, width: 0.4, height: height))
    }

    @Test("A Vision reading keeps the lines that match the subtitle's size and confidence")
    func filtersReadings() {
        let speech = line("Right now, don't be in a hurry?", y: 0.5)
        func texts(_ lines: [RecognizedSubtitleLine]) -> [String] { SubtitleNoiseFilter.subtitleLines(in: lines).map(\.text) }
        #expect(texts([line("x=WJ", 0.5, y: 0.02), line("- *", 0.5, y: 0.2), speech]) == [speech.text])
        #expect(texts([line("oo", y: 0.1, height: 0.08), speech]) == [speech.text], "Too small for this subtitle")
        #expect(texts([line("MA THRE", 0.3, y: 0.1), speech]) == [speech.text], "Vision is unsure")
        #expect(texts([line("No.", y: 0.1), speech]) == ["No.", speech.text])
        #expect(texts([line("I", 0.5, y: 0.4)]).isEmpty)
        #expect(texts([line("oh", 0.3, y: 0.4)]).isEmpty, "Two unsure letters on an empty screen")
        #expect(texts([line("Oh", y: 0.4)]) == ["Oh"])
        #expect(texts([line("03", 0.5, y: 0.4)]) == ["03"])
        #expect(texts([]).isEmpty)
    }

    @Test("Japanese credits beside an English line are dropped, and a centered Japanese lyric stays")
    func dropsCredits() {
        let english = line("The wind is calling", y: 0.5)
        var credit = line("企画プロデューサー", y: 0.1)
        credit.box = NormalizedTextBox(x: 0.65, y: 0.1, width: 0.3, height: 0.38)
        let lyric = line("風が呼んでいる", y: 0.1)
        #expect(SubtitleNoiseFilter.subtitleLines(in: [credit, english]) == [english])
        #expect(SubtitleNoiseFilter.subtitleLines(in: [lyric, english]) == [lyric, english])
        #expect(SubtitleNoiseFilter.subtitleLines(in: [credit]) == [credit], "Nothing else to compare it with")
    }

    @Test("Stage 2 may overrule only readings that grain could have made")
    func doubtfulReadings() {
        #expect(["I", "- *", "", "oh", "03", "TV"].allSatisfy(SubtitleNoiseFilter.isDoubtful))
        #expect(!["はい", "え", "Hey.", "Go now!"].contains(where: SubtitleNoiseFilter.isDoubtful))
    }

    @Test("Blips and unsure letters from an empty screen are phantoms")
    func phantoms() {
        func isPhantom(_ text: String, ms: Int = 1_000, exact: Bool = true, samples: Int = 4, confidence: Double = 0.9) -> Bool {
            var cue = ClusteredCue(
                startMs: 5_000, endMs: 5_000 + ms, startBracketLowMs: 4_750, endBracketHighMs: 5_250 + ms,
                representativeText: text, confidence: confidence, sampleTimestampsMs: (0..<samples).map { 5_000 + $0 * 250 }
            )
            cue.hasExactTimes = exact
            return SubtitleNoiseFilter.isPhantom(cue)
        }
        #expect(isPhantom("I"))
        #expect(isPhantom("x=WJ\n- *"))
        #expect(isPhantom("Hello there.", ms: 83), "Two frames")
        #expect(!isPhantom("Hello there.", ms: 120))
        #expect(!isPhantom("Hello there.", ms: 0, exact: false), "The real length is unknown")
        #expect(isPhantom("oh", samples: 1, confidence: 0.5))
        #expect(isPhantom("oh", exact: false, samples: 1), "Seen once and never found again")
        #expect(!isPhantom("Oh", samples: 1))
        #expect(!isPhantom("03", confidence: 0.3))
    }

    @Test("Stage 3 cleanup removes junk lines and flags words that Stage 2 could not see")
    func cleanup() {
        #expect(SubtitleCleanupEngine.cleanText("x=WJ\r\n- *\r\nRight now, don't be in a hurry?\r\ntake it easy.")
            == "Right now, don't be in a hurry?\ntake it easy.")
        for text in ["No!", "Hey.", "- Wait!", "03", "Taiyou no kizu", "♪ la la ♪"] {
            #expect(SubtitleCleanupEngine.cleanText(text) == text)
        }
        var input = CueClassificationInput(engineAText: "Hold the line.", engineBText: "Hold the line.", stage2Confidence: 1)
        #expect(SubtitleCleanupEngine.classifyCue(input).isVerified)
        input.stage2FoundNoText = true
        #expect(SubtitleCleanupEngine.classifyCue(input).reasons == [.ocrMismatch])
    }
}
