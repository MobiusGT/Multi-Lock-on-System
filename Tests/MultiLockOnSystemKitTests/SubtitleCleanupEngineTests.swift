import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-023 SubtitleCleanupEngine")
struct SubtitleCleanupEngineTests {
    @Test("Deterministic cleanup collapses stray spaces, fixes orphaned punctuation, dropped spaces, and I/l/1 swaps")
    func deterministicPostOCRCleanup() {
        let glossary = [
            ShowGlossaryEntry(term: "Celestial Being", readingOrAlias: "ソレスタルビーイング", category: "Organization"),
            ShowGlossaryEntry(term: "GN-001", readingOrAlias: "エクシア", category: "Term"),
        ]

        // Double spaces, orphaned punctuation spaces, ellipses normalization
        let spacingFixed = SubtitleCleanupEngine.cleanText(
            "Wait  ,  what  are  you doing ?  Hold on . . .",
            rules: .default,
            glossary: glossary
        )
        #expect(spacingFixed == "Wait, what are you doing? Hold on...")

        // VideOCR dropped-space recovery while preserving decimals & acronyms
        let droppedSpaces = SubtitleCleanupEngine.cleanText(
            "Hold on,Setsuna!Target is v2.0 from U.S.A.Wait.Stop!",
            rules: .default,
            glossary: glossary
        )
        #expect(droppedSpaces == "Hold on, Setsuna! Target is v2.0 from U.S.A. Wait. Stop!")

        // Subtitle Edit I / l / 1 repairs + Show Glossary confusable restoration + preserving GN-001
        let illFixed = SubtitleCleanupEngine.cleanText(
            "l'm sure we wiII protect CeIestial Being with GN-001!\nln fact , l think a1l systems are online.",
            rules: .default,
            glossary: glossary
        )
        #expect(illFixed == "I'm sure we will protect Celestial Being with GN-001!\nIn fact, I think all systems are online.")
    }

    @Test("Timing polish enforces min display time, merges short micro-gaps, resolves overlaps, and isolates Top/Bottom zones")
    func timingPolishRules() {
        let c1 = TimingCueWindow(zone: .bottom, startMs: 1_000, endMs: 1_400) // too short (< 800ms) -> extends to 1800ms
        let c2 = TimingCueWindow(zone: .bottom, startMs: 1_900, endMs: 3_000) // 100ms gap <= 150ms -> c1 snaps to 1900ms!
        let c3 = TimingCueWindow(zone: .bottom, startMs: 2_800, endMs: 4_500) // overlaps c2 -> c2 clamps to 2800ms!
        let topSign = TimingCueWindow(zone: .top, startMs: 1_200, endMs: 3_500) // separate zone -> untouched by bottom cues!

        let polished = SubtitleCleanupEngine.polishTimings([c1, c2, c3, topSign], rules: .default)
        #expect(polished[0].endMs == 1_900)
        #expect(polished[1].startMs == 1_900)
        #expect(polished[1].endMs == 2_800)
        #expect(polished[2].startMs == 2_800)
        #expect(polished[2].endMs == 4_500)
        // Top zone cue completely unaffected by overlapping bottom cues
        #expect(polished[3].startMs == 1_200)
        #expect(polished[3].endMs == 3_500)
    }

    @Test("Multi-signal cross-check auto-verifies high-confidence A/B agreement and assigns exact anomaly flags")
    func multiSignalClassification() {
        let knownDict: Set<String> = ["all", "targeting", "relays", "are", "online", "fire", "orbital", "cannon", "sector", "seven", "protect"]
        let glossary = [ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "プトレマイオス", category: "Ship")]

        // 1. Clean high-confidence A/B agreement -> auto-verified with zero flags
        let clean = SubtitleCleanupEngine.classifyCue(
            CueClassificationInput(
                engineAText: "All targeting relays are online.",
                engineBText: "All  targeting relays are online .",
                stage2Confidence: 0.98
            ),
            rules: .default,
            glossary: glossary,
            isKnownWord: { knownDict.contains($0.lowercased()) }
        )
        #expect(clean.cleanedText == "All targeting relays are online.")
        #expect(clean.isVerified)
        #expect(clean.reasons.isEmpty)

        // 2. Multi-anomaly cue: OCR Mismatch + Unknown Term + Missed-Line Probe + Dual Speaker + Typeset + Clipped + STT Divergence + QA
        let flagged = SubtitleCleanupEngine.classifyCue(
            CueClassificationInput(
                engineAText: "Hold fire on orbital bay.",
                engineBText: "Fire the orbital cannon at Zxyvortex!",
                stage2Confidence: 0.82,
                isMissingLineProbe: true,
                isDualSpeaker: true,
                isTypeset: true,
                isTextClipped: true,
                sttEnglish: "Do not fire the orbital cannon at sector seven!",
                qaSuggestion: "Hold fire on the orbital cannon!"
            ),
            rules: .default,
            glossary: glossary,
            isKnownWord: { knownDict.contains($0.lowercased()) }
        )
        #expect(!flagged.isVerified)
        #expect(flagged.reasons.contains(.ocrMismatch))
        #expect(flagged.reasons.contains(.missedLineProbe))
        #expect(flagged.reasons.contains(.dualSpeaker))
        #expect(flagged.reasons.contains(.typeset))
        #expect(flagged.reasons.contains(.clippedText))
        #expect(flagged.reasons.contains(.unknownTerm))
        #expect(flagged.reasons.contains(.sttMeaningDivergence))
        #expect(flagged.reasons.contains(.translationQA))
        #expect(flagged.unknownTerms == ["Zxyvortex"])

        // 3. Glossary term is recognized and never triggers Unknown Term
        let withGlossary = SubtitleCleanupEngine.classifyCue(
            CueClassificationInput(
                engineAText: "Protect Ptolemaios!",
                engineBText: "Protect Ptolemaios!",
                stage2Confidence: 0.99
            ),
            rules: .default,
            glossary: glossary,
            isKnownWord: { knownDict.contains($0.lowercased()) }
        )
        #expect(withGlossary.isVerified)
        #expect(withGlossary.unknownTerms.isEmpty)
    }

    @Test("Unknown Term keeps contractions and possessives whole, and reads no tags")
    func unknownTermWords() {
        // As in the dictionary of macOS, which knows a contraction but not its half.
        let known: Set<String> = ["couldn't", "find", "the", "station", "they", "weren't", "there", "said"]
        let glossary = [ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "Ptolemy", category: "Ship")]
        func unknown(_ text: String) -> [String] {
            SubtitleCleanupEngine.detectUnknownTerms(in: text, glossary: glossary) { known.contains($0.lowercased().replacing("’", with: "'")) }
        }
        #expect(unknown("Couldn't find the Ptolemaios's station") == [])
        #expect(unknown("They weren’t there, Ptolemy’s station said") == [])
        #expect(unknown(#"{\fnZxyfont\pos(10,20)}They said <i>Zxyvortex</i>, zxyvortex's station, NASA and Zxy"#) == ["Zxyvortex"])
    }

    @Test("Inline diff generator produces character-level spans for I/l glyph edits and word-level spans for word changes")
    func inlineDiffSpansForOCRDiffStrip() {
        // Character-level diff for single-glyph substitution inside a word
        let glyphDiff = SubtitleCleanupEngine.computeInlineDiff(
            engineA: "CeIestial Being",
            engineB: "Celestial Being"
        )
        #expect(glyphDiff.contains(where: { $0.kind == .removed && $0.text == "I" }))
        #expect(glyphDiff.contains(where: { $0.kind == .added && $0.text == "l" }))
        #expect(glyphDiff.filter { $0.kind != .added }.map(\.text).joined() == "CeIestial Being")
        #expect(glyphDiff.filter { $0.kind != .removed }.map(\.text).joined() == "Celestial Being")

        // Word-level diff for distinct word replacement
        let wordDiff = SubtitleCleanupEngine.computeInlineDiff(
            engineA: "Hold fire now.",
            engineB: "Open fire now."
        )
        #expect(wordDiff.contains(where: { $0.kind == .removed && $0.text == "Hold" }))
        #expect(wordDiff.contains(where: { $0.kind == .added && $0.text == "Open" }))
        #expect(wordDiff.contains(where: { $0.kind == .equal && $0.text.contains("fire now.") }))
    }
}
