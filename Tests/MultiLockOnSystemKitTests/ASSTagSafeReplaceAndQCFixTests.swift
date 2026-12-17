import Foundation
import MultiLockOnSystemKit
import Testing

// MARK: - 12-18 ASS-Tag-Safe Find & Replace

@Suite("12-18 ASS-tag-safe Find & Replace")
struct ASSTagSafeFindReplaceTests {
    private let tagged = #"{\an8\pos(100,200)\i1}Hold position, pos team{\i0}"#

    private func replace(_ text: String, _ query: String, _ replacement: String, _ options: FindReplaceOptions) throws -> ASSReplaceOutcome {
        try ASSTagSafeReplaceEngine.replace(in: text, query: query, replacement: replacement, options: options)
    }

    @Test("Lexer round-trips text, override blocks, escapes and an unterminated block")
    func lexerRoundTrip() {
        let samples = [
            tagged,
            #"Line one\Nline two\hend \{literal\} braces"#,
            #"Open {\b1 never closed"#,
            "Plain text\nwith a real newline",
            "",
        ]
        for sample in samples {
            #expect(ASSTextLexer.segments(sample).map(\.text).joined() == sample)
        }
        let kinds = ASSTextLexer.segments(#"{\i1}Hi\Nthere \{x\}"#).map(\.kind)
        #expect(kinds == [.overrideBlock, .text, .escape, .text, .escape, .text, .escape])
    }

    @Test("Plain text replaces literally, including regex metacharacters and $ in the replacement")
    func plainText() throws {
        let outcome = try replace("Cost is $100 (test). Cost is $100 (test).", "$100 (test)", "$1.00 [ok]", FindReplaceOptions(preserveASSTags: true))
        #expect(outcome.replacements == 2)
        #expect(outcome.text == "Cost is $1.00 [ok]. Cost is $1.00 [ok].")
    }

    @Test("Whole Word skips partial words and Case Sensitive respects casing")
    func wholeWordAndCase() throws {
        let text = "Lock the lock. LOCK it. Unlocking locked doors."
        let word = try replace(text, "lock", "seal", FindReplaceOptions(wholeWord: true, preserveASSTags: true))
        #expect(word.replacements == 3)
        #expect(word.text == "seal the seal. seal it. Unlocking locked doors.")

        let cased = try replace(text, "lock", "seal", FindReplaceOptions(caseSensitive: true, wholeWord: true, preserveASSTags: true))
        #expect(cased.replacements == 1)
        #expect(cased.text == "Lock the seal. LOCK it. Unlocking locked doors.")
    }

    @Test("Regex replacement expands $1 and $2 capture groups")
    func regexCaptureGroups() throws {
        let regex = FindReplaceOptions(useRegex: true, preserveASSTags: true)
        let honorific = try replace("Tieria-san, Lockon-san!", #"(\w+)-san"#, "$1", regex)
        #expect(honorific.replacements == 2)
        #expect(honorific.text == "Tieria, Lockon!")

        let swapped = try replace(#"{\i1}Stratos Lockon"#, #"(\w+) (\w+)"#, "$2 $1", regex)
        #expect(swapped.text == #"{\i1}Lockon Stratos"#)
    }

    @Test("Invalid regex and missing capture groups report inline errors without crashing")
    func invalidRegex() {
        let regex = FindReplaceOptions(useRegex: true, preserveASSTags: true)
        #expect(ASSTagSafeReplaceEngine.validate(query: "(unclosed", options: regex) == .invalidRegex)
        #expect(ASSTagSafeReplaceEngine.validate(query: "[a-", options: regex) == .invalidRegex)
        #expect(ASSTagSafeReplaceEngine.validate(query: "", options: regex) == .emptyQuery)
        #expect(
            ASSTagSafeReplaceEngine.validate(query: #"(\w+)"#, replacement: "$3", options: regex)
                == .missingCaptureGroup(reference: 3, available: 1)
        )
        #expect(ASSTagSafeReplaceEngine.validate(query: #"(\w+)"#, replacement: #"\$3 $1"#, options: regex) == nil)

        let preview = ASSTagSafeReplaceEngine.preview(
            [FindReplaceItem(id: UUID(), cueIndex: 1, startMs: 0, text: "Anything")],
            query: "(unclosed", replacement: "x", options: regex
        )
        #expect(preview.error == .invalidRegex)
        #expect(preview.proposals.isEmpty)
        #expect(ASSTagSafeReplaceEngine.countMatches(in: ["(unclosed"], query: "(unclosed", options: regex) == 0)
        #expect(throws: FindReplacePatternError.invalidRegex) {
            try ASSTagSafeReplaceEngine.replace(in: "x", query: "(", replacement: "", options: regex)
        }
        #expect(FindReplaceEngine.replaceAll(in: "keep (me", query: "(", replacement: "", options: regex) == ("keep (me", 0))
        #expect(!FindReplacePatternError.invalidRegex.message.isEmpty)
    }

    @Test("Override tags like \\an8, \\pos and \\i1 are never mutated, even when the query matches inside them")
    func tagsNeverMutated() throws {
        let safe = FindReplaceOptions(preserveASSTags: true)
        let pos = try replace(tagged, "pos", "POS", safe)
        #expect(pos.text == #"{\an8\pos(100,200)\i1}Hold POSition, POS team{\i0}"#)
        #expect(pos.replacements == 2)
        #expect(pos.skippedTagMatches == 1)

        let italic = try replace(tagged, "i1", "XX", safe)
        #expect(italic.text == tagged)
        #expect(italic.replacements == 0)
        #expect(italic.skippedTagMatches == 1)

        let anchors = try replace(tagged, #"\\an8|\\pos\([^)]*\)|\\i\d"#, "", FindReplaceOptions(useRegex: true, preserveASSTags: true))
        #expect(anchors.text == tagged)
        #expect(anchors.skippedTagMatches == 4)

        let lineBreak = try replace(#"NOW\NNever"#, "N", "n", FindReplaceOptions(caseSensitive: true, preserveASSTags: true))
        #expect(lineBreak.text == #"nOW\Nnever"#)
        #expect(lineBreak.skippedTagMatches == 1)

        // Turning protection off is an explicit opt-out that rewrites the raw string.
        let raw = try replace(tagged, "pos", "POS", FindReplaceOptions())
        #expect(raw.text.contains(#"\POS(100,200)"#))
    }

    @Test("Preview is deterministic and carries episode titles, counts and skipped-tag totals")
    func previewProposals() {
        let episode1 = UUID()
        let episode2 = UUID()
        let items = [
            FindReplaceItem(id: UUID(), cueIndex: 1, startMs: 1_000, text: #"{\pos(10,10)}Gundam Exia"#, episodeID: episode1, episodeTitle: "Episode 01"),
            FindReplaceItem(id: UUID(), cueIndex: 2, startMs: 2_000, text: "No match here", episodeID: episode1, episodeTitle: "Episode 01"),
            FindReplaceItem(id: UUID(), cueIndex: 1, startMs: 500, text: "Gundam, Gundam!", episodeID: episode2, episodeTitle: "Episode 02"),
        ]
        let options = FindReplaceOptions(wholeWord: true, preserveASSTags: true)
        let first = ASSTagSafeReplaceEngine.preview(items, query: "gundam", replacement: "Mobile Suit", options: options)
        let second = ASSTagSafeReplaceEngine.preview(items, query: "gundam", replacement: "Mobile Suit", options: options)
        #expect(first == second)
        #expect(first.error == nil)
        #expect(first.proposals.map(\.cueID) == [items[0].id, items[2].id])
        #expect(first.proposals.map(\.episodeTitle) == ["Episode 01", "Episode 02"])
        #expect(first.proposals.map(\.matchCount) == [1, 2])
        #expect(first.proposals[0].afterText == #"{\pos(10,10)}Mobile Suit Exia"#)
        #expect(first.proposals[0].beforeText == items[0].text)
        #expect(first.totalMatches == 3)
        #expect(first.episodeCount == 2)
    }
}

// MARK: - 12-18 SubtitleQCLinter anime release checks

@Suite("12-18 SubtitleQCLinter anime release checks")
struct SubtitleQCLinterReleaseChecksTests {
    private func cue(
        _ index: Int, _ start: Int, _ end: Int, _ text: String,
        zone: ZoneKind = .bottom, typeset: Bool = false, style: String? = nil
    ) -> SubtitleQCCueInput {
        SubtitleQCCueInput(index: index, startMs: start, endMs: end, zone: zone, text: text, isTypeset: typeset, styleName: style)
    }

    @Test("Existing S-040 checks still fire unchanged")
    func existingChecksPreserved() {
        let report = SubtitleQCLinter.lint(cues: [
            cue(1, 0, 300, "Too quick"),
            cue(2, 1_000, 2_000, "This line is far too long to read comfortably in one second flat"),
            cue(3, 1_500, 2_500, "Overlap..bad"),
            cue(4, 3_000, 3_000, "Zero"),
            cue(5, 4_000, 6_000, "<i>Open italics"),
        ])
        let categories = Set(report.issues.map(\.category))
        #expect(categories.isSuperset(of: [.flashDuration, .readingSpeed, .lineLength, .overlap, .punctuationHygiene]))
        #expect(report.issues.contains { $0.id.hasPrefix("qc-negdur-") })
        #expect(report.issues.contains { $0.summary == "Unclosed <i> italic tag" && $0.fixKind == .repairItalics })
    }

    @Test("Leaked full-width punctuation is flagged on English lines only, never on Japanese lines, tags or signs")
    func leakedJapanesePunctuation() {
        let english = cue(1, 0, 3_000, "Wait「here」。")
        let japanese = cue(2, 4_000, 7_000, "待って「ここ」。")
        let tagOnly = cue(3, 8_000, 11_000, #"Hello{\fn「Font」}there"#)
        let sign = cue(4, 12_000, 15_000, "Shop「OPEN」", typeset: true)
        let bilingual = cue(5, 16_000, 19_000, #"待って。\NWait、okay！"#)
        let ideographicSpace = cue(6, 20_000, 23_000, "Hello\u{3000}world")
        let report = SubtitleQCLinter.lint(cues: [english, japanese, tagOnly, sign, bilingual, ideographicSpace])
        let flagged = report.issues(in: .japanesePunctuation)
        #expect(Set(flagged.map(\.cueID)) == [english.id, bilingual.id, ideographicSpace.id])
        #expect(flagged.allSatisfy { $0.severity == .error && $0.fixKind == .normalizeJapanesePunctuation })
        #expect(flagged.first { $0.cueID == english.id }?.measuredValue == "「 」 。")
        #expect(flagged.first { $0.cueID == bilingual.id }?.measuredValue == "、 ！")
    }

    @Test("Malformed override braces are flagged and escaped \\{ \\} braces are respected")
    func malformedBraces() {
        let unclosed = cue(1, 0, 2_000, #"{\i1 Hello"#)
        let stray = cue(2, 3_000, 5_000, "Hello}")
        let nested = cue(3, 6_000, 8_000, #"{\i1{\b1}}Hi"#)
        let escaped = cue(4, 9_000, 11_000, #"Use \{braces\} literally"#)
        let clean = cue(5, 12_000, 14_000, #"{\an8}Fine"#)
        let report = SubtitleQCLinter.lint(cues: [unclosed, stray, nested, escaped, clean])
        let braces = report.issues(in: .assTagSyntax)
        #expect(braces.first { $0.cueID == unclosed.id }?.summary == "Unclosed { ASS override block")
        #expect(braces.first { $0.cueID == stray.id }?.summary == "Stray } outside an ASS override block")
        #expect(braces.first { $0.cueID == nested.id }?.summary == "Nested { inside an ASS override block")
        #expect(!braces.contains { $0.cueID == escaped.id || $0.cueID == clean.id })
        #expect(braces.allSatisfy { $0.severity == .error })
        // The brace finding is not duplicated under Punctuation & Hygiene.
        #expect(!report.issues(in: .punctuationHygiene).contains { $0.cueID == unclosed.id && $0.measuredValue == "{" })
    }

    @Test("Missing style references are flagged only when available style names are passed in")
    func missingStyle() {
        let script = """
        [Script Info]
        Title: Test

        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: *Default,Arial,48
        Style: Top,Arial,48
        Style: OP-Romaji,Arial,40

        [Events]
        Style: NotAStyle,Arial,40
        """
        let names = SubtitleQCLinter.styleNames(inASS: script)
        #expect(names == ["Default", "Top", "OP-Romaji"])

        let dialogue = cue(1, 0, 2_000, "Fine")
        let top = cue(2, 3_000, 5_000, "Also fine", zone: .top)
        let sign = cue(3, 6_000, 8_000, "Sign", typeset: true)
        let reset = cue(4, 9_000, 11_000, #"Sing {\rOP-Romaji}along {\rKaraoke-Ruby}now"#)
        let imported = cue(5, 12_000, 14_000, "Imported", style: "Flashback")

        let report = SubtitleQCLinter.lint(cues: [dialogue, top, sign, reset, imported], availableStyleNames: names)
        let missing = report.issues(in: .missingStyle)
        #expect(Set(missing.map(\.cueID)) == [sign.id, reset.id, imported.id])
        #expect(missing.first { $0.cueID == sign.id }?.measuredValue == "Typeset")
        #expect(missing.first { $0.cueID == reset.id }?.measuredValue == "Karaoke-Ruby")
        #expect(missing.first { $0.cueID == imported.id }?.summary == "Style “Flashback” is not defined in [V4+ Styles]")

        let unchecked = SubtitleQCLinter.lint(cues: [dialogue, top, sign, reset, imported])
        #expect(unchecked.issues(in: .missingStyle).isEmpty)
    }

    @Test("Dialogue on screen longer than 7 s is flagged as hanging; signs are skipped")
    func hangingDialogue() {
        let hanging = cue(1, 0, 7_500, "I keep talking for a very long time")
        let limit = cue(2, 10_000, 17_000, "Exactly seven seconds of dialogue here")
        let sign = cue(3, 20_000, 32_000, "STATION", typeset: true)
        let report = SubtitleQCLinter.lint(cues: [hanging, limit, sign])
        let flagged = report.issues(in: .hangingDialogue)
        #expect(flagged.map(\.cueID) == [hanging.id])
        #expect(flagged.first?.severity == .warning)
        #expect(flagged.first?.measuredValue == "7.5 s")
    }

    @Test("Same-zone collisions promote the shorter cue when Top is free and stay quiet otherwise")
    func sameZoneCollision() {
        let long = cue(1, 1_000, 5_000, "This is the main speaker")
        let short = cue(2, 2_000, 3_500, "Interjection")
        let report = SubtitleQCLinter.lint(cues: [long, short])
        let collisions = report.issues(in: .zoneCollision)
        #expect(collisions.map(\.cueID) == [short.id])
        #expect(collisions.first?.fixKind == .moveToTopZone)
        #expect(collisions.first?.measuredValue == "1500 ms")
        // The existing overlap warning is still reported alongside it.
        #expect(!report.issues(in: .overlap).isEmpty)

        let occupied = cue(3, 2_500, 3_000, "Already on top", zone: .top)
        #expect(SubtitleQCLinter.zoneCollisions(cues: [long, short, occupied]).isEmpty)

        let slip = cue(4, 4_800, 7_000, "Small timing slip")
        #expect(SubtitleQCLinter.zoneCollisions(cues: [long, slip]).isEmpty)

        let pinned = cue(5, 2_000, 3_500, #"{\pos(960,1000)}Pinned"#)
        let fallback = SubtitleQCLinter.zoneCollisions(cues: [long, pinned])
        #expect(fallback.map(\.promotedCueID) == [long.id])
        #expect(fallback.first?.partnerCueIndex == 5)
    }
}

// MARK: - 12-18 SubtitleQCFixEngine

@Suite("12-18 SubtitleQCFixEngine (strictly manual)")
struct SubtitleQCFixEngineTests {
    private func cue(_ index: Int, _ start: Int, _ end: Int, _ text: String, zone: ZoneKind = .bottom, typeset: Bool = false) -> SubtitleQCCueInput {
        SubtitleQCCueInput(index: index, startMs: start, endMs: end, zone: zone, text: text, isTypeset: typeset)
    }

    /// Letters and digits of the visible text, so a fix can only move punctuation, spacing and tags.
    private func wording(_ text: String) -> String {
        String(SubtitleQCLinter.extractVisibleLines(from: text).joined(separator: " ").filter { $0.isLetter || $0.isNumber })
    }

    @Test("Japanese punctuation is normalized outside {…} tags and Japanese lines are kept")
    func normalizePunctuation() {
        #expect(SubtitleQCFixEngine.normalizingJapanesePunctuation(in: #"{\fn「Font」}Wait、「here」。"#)
            == #"{\fn「Font」}Wait, "here"."#)
        #expect(SubtitleQCFixEngine.normalizingJapanesePunctuation(in: #"待って。\NWait、okay！Really？"#)
            == #"待って。\NWait, okay!Really?"#)
        #expect(SubtitleQCFixEngine.normalizingJapanesePunctuation(in: "『Exia』 is here、 ready") == "'Exia' is here, ready")
        #expect(SubtitleQCFixEngine.normalizingJapanesePunctuation(in: "Hello\u{3000}world\u{3000}") == "Hello world")
        #expect(SubtitleQCFixEngine.normalizingJapanesePunctuation(in: "待って「ここ」。") == "待って「ここ」。")
    }

    @Test("A collision proposes flipping the shorter overlapping cue to Top (\\an8) without a text change")
    func collisionFlip() throws {
        let long = cue(1, 1_000, 5_000, "This is the main speaker")
        let short = cue(2, 2_000, 3_500, "Interjection")
        let proposals = SubtitleQCFixEngine.proposals(for: [long, short])
        let flip = try #require(proposals.first { $0.kind == .moveToTopZone })
        #expect(proposals.count == 1)
        #expect(flip.cueID == short.id)
        #expect(flip.mutation == SubtitleQCFixMutation(moveToTopZone: true))
        #expect(flip.category == .zoneCollision)
        #expect(flip.afterSummary == "Top (\\an8)")
        #expect(flip.beforeSummary.contains("#1"))
    }

    @Test("Unclosed italics are closed at the end of the cue; stray closers are left alone")
    func italicRepair() {
        #expect(SubtitleQCFixEngine.closingItalics(in: "<i>Hello there") == "<i>Hello there</i>")
        #expect(SubtitleQCFixEngine.closingItalics(in: #"He said {\i1}no way "#) == #"He said {\i1}no way{\i0} "#)
        let stray = cue(1, 0, 2_000, "Hello</i> there")
        #expect(!SubtitleQCFixEngine.proposals(for: [stray]).contains { $0.kind == .repairItalics })

        let open = cue(2, 3_000, 5_000, "<i>Open italics")
        let proposal = SubtitleQCFixEngine.proposals(for: [open]).first { $0.kind == .repairItalics }
        #expect(proposal?.mutation.textChange == SubtitleQCTextChange(before: "<i>Open italics", after: "<i>Open italics</i>"))
        let relinted = SubtitleQCLinter.lint(cues: [cue(2, 3_000, 5_000, "<i>Open italics</i>")])
        #expect(!relinted.issues.contains { $0.summary.contains("italic") })
    }

    @Test("Fixes never change wording and compose into one change per cue")
    func wordingPreservedAndResolved() throws {
        let messy = cue(1, 0, 3_000, "Wait 「here」  now")
        let tagged = cue(2, 4_000, 6_000, #"{\i1}Hello {\b1} world、 okay"#)
        let italic = cue(3, 7_000, 9_000, #"Look {\i1}there"#)
        let cues = [messy, tagged, italic]
        let proposals = SubtitleQCFixEngine.proposals(for: cues)
        #expect(!proposals.isEmpty)
        for proposal in proposals {
            let change = try #require(proposal.mutation.textChange)
            #expect(wording(change.before) == wording(change.after))
        }

        let resolved = SubtitleQCFixEngine.resolve(proposals)
        #expect(resolved.map(\.cueID) == [messy.id, tagged.id, italic.id])
        #expect(resolved[0].updatedText == #"Wait "here" now"#)
        #expect(resolved[0].kinds == [.normalizeJapanesePunctuation, .collapseSpaces])
        #expect(resolved[1].updatedText == #"{\i1}Hello {\b1}world, okay"#)
        #expect(resolved[2].updatedText == #"Look {\i1}there{\i0}"#)
        #expect(resolved.allSatisfy { !$0.moveToTopZone && $0.changesText })

        // Every finding the fixes target is gone after applying them.
        let fixed = cues.map { cue in
            var copy = cue
            copy.text = resolved.first { $0.cueID == cue.id }?.updatedText ?? cue.text
            return copy
        }
        #expect(SubtitleQCLinter.lint(cues: fixed).fixableIssueCount == 0)
    }

    @Test("Clean cues, signs and noise produce no proposals")
    func emptyOnCleanCues() {
        let clean = [
            cue(1, 0, 2_000, "All good here."),
            cue(2, 3_000, 5_000, #"{\an8}Top line"#, zone: .top),
            cue(3, 6_000, 8_000, "看板「営業中」", typeset: true),
            cue(4, 9_000, 11_000, "Sign「OPEN」  now", typeset: true),
            SubtitleQCCueInput(index: 5, startMs: 12_000, endMs: 14_000, text: "Noise「x」", isNoise: true),
        ]
        #expect(SubtitleQCFixEngine.proposals(for: clean).isEmpty)
        #expect(SubtitleQCFixEngine.resolve([]).isEmpty)
    }
}
