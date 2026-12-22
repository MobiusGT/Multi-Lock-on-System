import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("17e Find & Replace across tracks, and rules saved for the season")
struct FindReplaceTrackEngineTests {
    private let engine = HonorificsExportEngine()

    private func item(_ text: String, secondary: String = "", evidence: String? = nil, locks: CueLockFlags = []) -> FindReplaceItem {
        let cue = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1_000, text: text)
        return FindReplaceItem(
            id: UUID(), cueIndex: 1, startMs: 0, text: text, locks: locks, secondaryText: secondary,
            trackTexts: FindReplaceTrackTexts(HonorificsExportCue(cue, englishWithHonorifics: evidence), engine: engine)
        )
    }

    private func preview(
        _ items: [FindReplaceItem], _ find: String, _ replace: String, track: FindReplaceTrack = .both,
        options: FindReplaceOptions = .init(caseSensitive: false, wholeWord: false)
    ) -> FindReplacePreview {
        ASSTagSafeReplaceEngine.preview(items, query: find, replacement: replace, options: options, track: track, engine: engine)
    }

    @Test("A corrected name keeps its honorific in every track scope", arguments: FindReplaceTrack.allCases)
    func nameKeepsHonorific(track: FindReplaceTrack) {
        let result = preview([item("Ychko-san, wait!"), item("Nothing here")], "Ychko", "Yohko", track: track)
        #expect(result.proposals.map(\.afterText) == ["Yohko-san, wait!"] && result.totalMatches == 1)
        let shown = result.proposals.first?.pieces.map(\.after).joined()
        #expect(shown == (track == .eng ? "Yohko, wait!" : "Yohko-san, wait!"))
    }

    @Test("Text that only one track shows is found only there")
    func trackOnlyText() {
        let cue = item("Akari-san, wait!")
        #expect(preview([cue], "-san", "-chan", track: .enm).proposals.first?.afterText == "Akari-chan, wait!")
        #expect(preview([cue], "-san", "-chan", track: .eng).proposals.isEmpty)
        // `Akari,` exists only without the honorific, which stays in the stored line.
        #expect(preview([cue], "Akari, wait", "Akari, stop", track: .enm).proposals.isEmpty)
        for track in [FindReplaceTrack.eng, .both] {
            #expect(preview([cue], "Akari, wait", "Akari, stop", track: track).proposals.first?.afterText == "Akari-san, stop!")
        }
    }

    @Test("Honorifics known only from the audio survive the fix")
    func evidence() {
        let cue = item("Ychko, wait!", evidence: "Ychko-san, wait!")
        for track in FindReplaceTrack.allCases {
            #expect(preview([cue], "Ychko", "Yohko", track: track).proposals.first?.afterText == "Yohko-san, wait!", "\(track)")
        }
    }

    @Test("The second speaker is searched too")
    func secondSpeaker() throws {
        let result = preview([item("Wait!", secondary: "Ychko, run"), item("Ychko?", secondary: "Ychko!")], "Ychko", "Yohko")
        #expect(result.totalMatches == 3)
        let first = try #require(result.proposals.first)
        #expect(first.beforeText == first.afterText && first.secondaryAfter == "Yohko, run")
        #expect(result.proposals[1].afterText == "Yohko?" && result.proposals[1].secondaryAfter == "Yohko!")
        #expect(result.proposals[1].pieces.map(\.after).joined() == "Yohko?\nYohko!")
    }

    @Test("Pieces mark each match, keep tags and join back to the text")
    func pieces() throws {
        let text = "{\\i1}Ychko{\\i0}\\Nand Ychkos"
        let proposal = try #require(preview([item(text)], "ychko", "Yohko").proposals.first)
        #expect(proposal.pieces.map(\.before).joined() == text)
        #expect(proposal.pieces.map(\.after).joined() == proposal.afterText)
        #expect(proposal.pieces.filter(\.isMatch).map(\.isWholeWord) == [true, false])
        let locked = preview([item("Ychko", locks: [.text]), item("Ychko", locks: [.timing])], "Ychko", "Yohko")
        #expect(locked.skippedLockedCount == 1 && locked.proposals.count == 1)
    }

    // MARK: Season OCR Memory

    private func proposals(_ texts: [String], _ find: String, _ replace: String, wholeWord: Bool = false) -> [FindReplaceMatchProposal] {
        preview(texts.map { item($0) }, find, replace, options: .init(caseSensitive: false, wholeWord: wholeWord)).proposals
    }

    @Test("Saving twice keeps one rule, and the found spelling is the pattern")
    func savesWithoutDuplicates() {
        var memory = OCRCorrectionMemory.empty
        let found = proposals(["Ychko!", "Where is Ychko?"], "ychko", "Yohko")
        #expect(OCRCorrectionMemoryEngine.saveReplacements(in: found, wholeWord: false, to: &memory) == 1)
        OCRCorrectionMemoryEngine.saveReplacements(in: found, wholeWord: false, to: &memory)
        #expect(memory.rules.count == 1)
        let rule = memory.rules[0]
        #expect(rule.pattern == "Ychko" && rule.replacement == "Yohko" && rule.kind == .singleWord)
        #expect(rule.isEnabled && rule.isUserConfirmed && rule.appliesAutomatically && rule.scope.isEmpty)

        // Another correction updates the rule, and the opposite one replaces it.
        OCRCorrectionMemoryEngine.saveReplacements(in: proposals(["Ychko"], "Ychko", "Youko"), wholeWord: false, to: &memory)
        #expect(memory.rules.map(\.replacement) == ["Youko"] && memory.rules[0].id == rule.id)
        OCRCorrectionMemoryEngine.saveReplacements(in: proposals(["Youko"], "Youko", "Ychko"), wholeWord: false, to: &memory)
        #expect(memory.rules.map(\.pattern) == ["Youko"])
    }

    @Test("A match inside a word is saved as one")
    func ruleKinds() {
        var memory = OCRCorrectionMemory.empty
        OCRCorrectionMemoryEngine.saveReplacements(in: proposals(["modem times"], "dem", "dern"), wholeWord: false, to: &memory)
        #expect(memory.rules.first?.kind == .glyphConfusion)
        memory = .empty
        OCRCorrectionMemoryEngine.saveReplacements(in: proposals(["the Ychko san"], "Ychko san", "Yohko-san"), wholeWord: true, to: &memory)
        #expect(memory.rules.first?.kind == .singleWord)
        // Inside words this would turn a correct `Yohko` into `Yohkoo`.
        memory = .empty
        let growing = proposals(["Yohks"], "Yohk", "Yohko")
        #expect(OCRCorrectionMemoryEngine.saveReplacements(in: growing, wholeWord: false, to: &memory) == 0 && memory.isEmpty)
        #expect(OCRCorrectionMemoryEngine.saveReplacements(in: proposals(["Yohk!"], "Yohk", "Yohko"), wholeWord: false, to: &memory) == 1)
        #expect(!OCRCorrectionMemoryEngine.canSaveRule(pattern: "{\\i1}", replacement: "x"))
        #expect(!OCRCorrectionMemoryEngine.canSaveRule(pattern: "a", replacement: "a"))
    }

    @Test("Only saved rules correct new cues, and older presets keep theirs manual")
    func automaticRules() throws {
        let old = Data(#"{"rules":[{"pattern":"rn","replacement":"m","kind":"glyphConfusion","isUserConfirmed":true}]}"#.utf8)
        var memory = try JSONDecoder().decode(OCRCorrectionMemory.self, from: old)
        #expect(OCRCorrectionMemoryEngine.automaticRules(in: memory, activeScope: .unscoped).isEmpty)
        OCRCorrectionMemoryEngine.saveReplacements(in: proposals(["Ychko"], "Ychko", "Yohko"), wholeWord: true, to: &memory)
        memory = try JSONDecoder().decode(OCRCorrectionMemory.self, from: JSONEncoder().encode(memory))
        let rules = OCRCorrectionMemoryEngine.automaticRules(in: memory, activeScope: OCRCorrectionScope(languageCode: "jpn"))
        #expect(rules.map(\.pattern) == ["Ychko"])
        #expect(OCRCorrectionMemoryEngine.corrected("{\\an8}Ychko, Ychkos corner", rules: rules) == "{\\an8}Yohko, Ychkos corner")
        memory.rules[1].isEnabled = false
        #expect(OCRCorrectionMemoryEngine.automaticRules(in: memory, activeScope: .unscoped).isEmpty)
    }
}
