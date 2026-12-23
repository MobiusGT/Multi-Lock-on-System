import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18b Subtitle hygiene: findings, fixes and dismissals")
struct SubtitleHygieneEngineTests {
    private func cue(
        _ text: String, index: Int = 1, typeset: Bool = false, noise: Bool = false, locks: CueLockFlags = [], dismissed: Set<String> = []
    ) -> SubtitleQCCueInput {
        SubtitleQCCueInput(
            index: index, startMs: index * 3_000, endMs: index * 3_000 + 2_500, text: text, isTypeset: typeset, isNoise: noise,
            locks: locks, dismissedRuleIDs: dismissed
        )
    }

    private func rules(_ text: String) -> [SubtitleHygieneRule] {
        SubtitleHygieneEngine.findings(for: cue(text)).map(\.rule)
    }

    private func fixed(_ text: String) -> String {
        SubtitleHygieneEngine.fix(for: cue(text))?.updatedText ?? text
    }

    @Test("Each rule finds its mistake and says how to fix it", arguments: [
        ("Overlap..bad", SubtitleHygieneRule.ellipsis, "Overlap...bad"),
        ("Wait..", .ellipsis, "Wait..."),
        ("Wait....", .ellipsis, "Wait..."),
        ("Wait . . . what?", .ellipsis, "Wait ... what?"),
        ("Wait…… what?", .ellipsis, "Wait… what?"),
        ("What..?", .ellipsis, "What...?"),
        ("At 5 p.m..", .ellipsis, "At 5 p.m."),
        ("Ropes, nails, etc..", .ellipsis, "Ropes, nails, etc."),
        ("Well,, yes", .repeatedPunctuation, "Well, yes"),
        ("Well, , yes", .repeatedPunctuation, "Well, yes"),
        ("What??!", .repeatedPunctuation, "What?!"),
        ("What!!?", .repeatedPunctuation, "What!?"),
        ("Hey !", .spaceBeforePunctuation, "Hey!"),
        ("Well , yes", .spaceBeforePunctuation, "Well, yes"),
        ("Well ,yes", .spaceBeforePunctuation, "Well, yes"),
        ("Mr . Smith", .spaceBeforePunctuation, "Mr. Smith"),
        ("What ?!", .spaceBeforePunctuation, "What?!"),
        ("Listen :", .spaceBeforePunctuation, "Listen:"),
        ("\"Go\" , he said", .spaceBeforePunctuation, "\"Go\", he said"),
        ("Hello  world", .extraSpaces, "Hello world"),
        ("  Hello", .extraSpaces, "Hello"),
        ("Hello  \nworld", .extraSpaces, "Hello\nworld"),
        ("\"\"Hello\"\"", .quotes, "\"Hello\""),
        ("''Hello''", .quotes, "\"Hello\""),
        ("He said \" Hello \" to me", .quotes, "He said \"Hello\" to me"),
        ("“ Hello ”", .quotes, "“Hello”"),
        ("“Hello\"", .quotes, "“Hello”"),
        ("\"Hello”", .quotes, "“Hello”"),
        ("”Hello”", .quotes, "“Hello”"),
        ("Don`t go", .quotes, "Don't go"),
        ("<i>Open italics", .unclosedItalics, "<i>Open italics</i>"),
        ("Wait「here」。", .japanesePunctuation, "Wait\"here\"."),
        ("Well,yes", .missingSpace, "Well, yes"),
        ("Stop!Now", .missingSpace, "Stop! Now"),
        ("It is done.I'm sure", .missingSpace, "It is done. I'm sure"),
    ])
    func findings(text: String, rule: SubtitleHygieneRule, expected: String) throws {
        let found = SubtitleHygieneEngine.findings(for: cue(text))
        let finding = try #require(found.first)
        #expect(found.map(\.rule) == [rule] && finding.ruleID == rule.rawValue)
        #expect(finding.isAutoFixable && finding.suggestedFix == expected && !finding.message.isEmpty && !finding.excerpt.isEmpty)
        #expect(fixed(text) == expected)
        #expect(rules(expected).isEmpty, "the fix leaves nothing behind")
    }

    @Test("Correct dialogue is never reported", arguments: [
        "Wait... what?", "...and then", "I... I don't know.", "Wait ... what", "Right. ...Wait, what?", "Well... ...I guess",
        "What?!", "No!!", "Huh??", "Eh?!?!", "Mr. Smith", "Dr. Who?", "e.g. this", "etc., etc.", "U.S.A.", "at 5 p.m.", "3.5 million",
        "a .45 caliber", "Give me that. .45 rounds", "a .com company", "10:30", "It was 3 : 2", "pages 1..10", "../folder", "100%!",
        "Hi :)", "Hi ;)", "rock 'n' roll", "'Cause I said so", "the '90s", "She said, 'Don't!'", "He said \"hi\"",
        "\"Hello,\" he said, \"world.\"", "Hello\" he said, \"World", "\"She said \"hi\"\"", "\"An open quote", "and it closes here.\"",
        "“It's 5\" long", "a 5\" x 7\" photo", "- What?\n- Nothing.", "- ...\n- ?", "- !", "♪ la la ♪", "Well— no.", "[ DOOR OPENS ]",
        "( sighs )", "Hello \nworld", "Hello ", "待って……", "「はい」。", "待って。\nOkay.", "……", #"{\an8\pos(1,2)}Fine"#, "<i>Fine</i>",
        #"What\h?"#, #"Two\h\hhard spaces"#, "C'est la vie", "Yahoo!, I guess", "a Ph.D student", "a Ph.D", "Node.JS", "1,000 yen", "www.Example.Com", "at Example.Com", "say \"yes,\"she", "Tom, Dick, and Harry", "K-ON!",
    ])
    func correctText(text: String) {
        #expect(rules(text).isEmpty)
        #expect(fixed(text) == text)
    }

    @Test("Tags, line breaks and escapes stay where they are")
    func tags() {
        #expect(fixed(#"{\i1}Hello {\b1} world{\i0} , okay"#) == #"{\i1}Hello {\b1}world{\i0}, okay"#)
        #expect(fixed(#"<i>Hello</i> ,\NMr . Smith.."#) == #"<i>Hello</i>,\NMr. Smith..."#)
        #expect(fixed(#"{\fnA..B , C}Fine  text"#) == #"{\fnA..B , C}Fine text"#)
        #expect(fixed(#"\{Wait ..\}"#) == #"\{Wait ...\}"#)
    }

    @Test("One fix repairs everything in the cue, also what another fix uncovers")
    func oneFixPerCue() throws {
        #expect(fixed("Hello  、 world  !") == "Hello, world!")
        #expect(fixed("\"\" Wait..  what ??! \"\"") == "\"Wait... what?!\"")
        let resolution = try #require(SubtitleHygieneEngine.fix(for: cue("Well ,,  what ??!")))
        #expect(resolution.updatedText == "Well, what?!" && resolution.originalText == "Well ,,  what ??!" && !resolution.moveToTopZone)
        #expect(resolution.kinds.contains(.removeRepeatedPunctuation) && resolution.kinds.contains(.collapseSpaces))
    }

    @Test("A fix keeps every letter and is stable", arguments: [
        "\"\" Wait..  what ??! \"\"", "Hello  、 world  !", "“ Don`t  go .. \"", "a . . b , , c ……", "Mr . Smith , etc.. !!?", "''Well''  ,  no . . .",
        "<i>So  , what", "….. ?? ! , .", "\" \" \" \"", "，。 x 、 y", "a .\nb ,\n c  ", ". . .. ... .... . .",
    ])
    func stableAndLossless(text: String) {
        func letters(_ text: String) -> String { String(ASSTextLexer.visibleLines(text).joined().filter { $0.isLetter || $0.isNumber }) }
        let once = fixed(text)
        #expect(fixed(once) == once)
        #expect(letters(once.replacing("</i>", with: "")) == letters(text))
        #expect(SubtitleHygieneEngine.findings(for: cue(once)).allSatisfy { !$0.isAutoFixable })
    }

    @Test("Empty lines and stray closers need a person, signs keep their own punctuation, noise has no warnings")
    func notFixable() {
        #expect(SubtitleHygieneEngine.findings(for: cue(" \n ")).map { ($0.rule == .emptyText) && !$0.isAutoFixable } == [true])
        let stray = SubtitleHygieneEngine.findings(for: cue("Hello</i> there"))
        #expect(stray.map(\.rule) == [.unclosedItalics] && stray.allSatisfy { !$0.isAutoFixable })
        #expect(SubtitleHygieneEngine.findings(for: cue("OPEN  24 H ..", typeset: true)).isEmpty)
        #expect(SubtitleHygieneEngine.findings(for: cue("", typeset: true)).map(\.rule) == [.emptyText])
        #expect(SubtitleHygieneEngine.findings(for: cue("Noise  ..", noise: true)).isEmpty)
    }

    @Test("Auto-Fix Hygiene skips dismissed warnings and counts locked cues")
    func batch() {
        let cues = [
            cue("Hello  world", index: 1), cue("Fine.", index: 2), cue("Locked  text", index: 3, locks: [.text]),
            cue("Timing only  locked", index: 4, locks: [.timing]), cue("What??!  Really ?", index: 5, dismissed: ["repeated-punctuation"]),
            cue("So..", index: 6, dismissed: ["ellipsis"]), cue("Locked  and dismissed", index: 7, locks: [.text], dismissed: ["extra-spaces"]),
        ]
        let batch = SubtitleHygieneEngine.batch(for: cues)
        #expect(batch.fixes.map(\.updatedText) == ["Hello world", "Timing only locked", "What??! Really?"])
        #expect(batch.fixes.map(\.cueID) == [cues[0].id, cues[3].id, cues[4].id] && batch.skippedLockedCount == 1)

        let report = SubtitleHygieneEngine.report(for: cues)
        #expect(Set(report.findings.keys) == [cues[0].id, cues[2].id, cues[3].id, cues[4].id])
        #expect(report.fixableCount == batch.fixes.count && report.lockedCount == batch.skippedLockedCount && report.dismissedCount == 3)
        #expect(SubtitleHygieneEngine.findings(for: cues[5], includingDismissed: true).map(\.ruleID) == ["ellipsis"])
    }

    @Test("Pre-Export QC reports the same findings, without the dismissed ones")
    func linter() {
        let messy = cue("What ?  Really..", index: 1), dismissed = cue("So..", index: 2, dismissed: ["ellipsis"])
        let report = SubtitleQCLinter.lint(cues: [messy, dismissed])
        let hygiene = report.issues(in: .punctuationHygiene)
        let findings = SubtitleHygieneEngine.findings(for: messy)
        #expect(findings.count == 3 && hygiene.allSatisfy { $0.cueID == messy.id })
        #expect(Set(hygiene.map(\.summary)) == Set(findings.map(\.message)) && hygiene.allSatisfy { $0.fixKind != nil })
        #expect(Set(hygiene.map(\.id)).count == 3 && report.dismissedCount == 1)
        #expect(SubtitleQCFixEngine.proposals(for: [messy, dismissed]).allSatisfy { $0.cueID == messy.id })
        #expect(SubtitleQCLinter.lint(cues: [cue("Fine.")]).dismissedCount == 0)
    }

    @Test("Rule IDs are stored with cues, so they never change")
    func stableIDs() {
        #expect(SubtitleHygieneRule.allCases.map(\.rawValue) == [
            "empty-text", "unclosed-italics", "japanese-punctuation", "repeated-punctuation", "ellipsis", "quotes",
            "space-before-punctuation", "extra-spaces", "missing-space",
        ])
        #expect(SubtitleHygieneRule.allCases.allSatisfy { !$0.rawValue.contains("|") })
    }
}
