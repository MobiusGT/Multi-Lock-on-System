import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("12-13 Strictly Manual Smart Line-Break & CPS Rewrapper")
struct SubtitleRewrapperTests {
    private static func cue(
        _ text: String, start: Int = 0, end: Int = 4_000, speaker: String = "",
        top: Bool = false, typeset: Bool = false, noise: Bool = false, locked: Bool = false
    ) -> SubtitleRewrapInput {
        SubtitleRewrapInput(id: UUID(), startMs: start, endMs: end, text: text, isTopZone: top, speaker: speaker,
                            isTypeset: typeset, isNoise: noise, isLocked: locked)
    }

    /// Visible words in order, ignoring breaks and override blocks.
    private static func words(_ text: String) -> [String] {
        SubtitleRewrapper.visibleText(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func lines(_ text: String) -> [String] {
        SubtitleRewrapper.visibleText(text).components(separatedBy: "\n")
    }

    @Test("A line over 42 characters splits bottom-heavy at a word boundary without changing words")
    func wrapsLongLine() throws {
        let input = Self.cue("I never thought that we would meet again in a place like this one")
        let proposal = try #require(SubtitleRewrapper.propose([input]).first)
        #expect(proposal.cueIDs == [input.id])
        #expect(proposal.reasons == [.tooLong])
        #expect(Self.words(proposal.proposedText) == Self.words(input.text))
        let lines = Self.lines(proposal.proposedText)
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.count <= 42 })
        #expect(lines[0].count <= lines[1].count)
        #expect(proposal.before.maxLineLength == input.text.count)
        #expect(proposal.after.maxLineLength == lines.map(\.count).max())
        #expect(proposal.after.lineCount == 2)
    }

    @Test("More than two lines reflow into two balanced lines with identical wording")
    func reflowsFourLines() throws {
        let input = Self.cue("We have to\ngo right now,\nbefore the guards\ncome back and find us here")
        let proposal = try #require(SubtitleRewrapper.propose([input]).first)
        #expect(proposal.reasons.contains(.tooManyLines))
        #expect(proposal.before.lineCount == 4)
        #expect(Self.words(proposal.proposedText) == Self.words(input.text))
        let lines = Self.lines(proposal.proposedText)
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.count <= 42 })
        #expect(lines[0].count <= lines[1].count + 6, "split should not be top-heavy")
    }

    @Test("Short multi-line text that fits joins into a single line")
    func joinsShortThreeLines() throws {
        let proposal = try #require(SubtitleRewrapper.propose([Self.cue("No.\nNot\nyet.")]).first)
        #expect(proposal.proposedText == "No. Not yet.")
        #expect(proposal.after.lineCount == 1)
    }

    @Test("Grossly unbalanced two-line splits are rebalanced")
    func rebalancesLopsidedSplit() throws {
        let input = Self.cue("I really can't believe that you would actually\ndo it")
        let proposal = try #require(SubtitleRewrapper.propose([input]).first)
        #expect(proposal.reasons.contains(.unbalanced) || proposal.reasons.contains(.tooLong))
        let lines = Self.lines(proposal.proposedText)
        #expect(lines.count == 2)
        #expect(abs(lines[0].count - lines[1].count) < abs(46 - 5))
        #expect(Self.words(proposal.proposedText) == Self.words(input.text))
    }

    @Test("ASS override blocks stay attached and don't count toward visible width")
    func preservesOverrideTags() throws {
        let input = Self.cue("{\\an8}{\\i1}This line is far too long to fit on one subtitle row{\\i0}")
        let proposal = try #require(SubtitleRewrapper.propose([input]).first)
        #expect(proposal.proposedText.hasPrefix("{\\an8}{\\i1}This "))
        #expect(proposal.proposedText.hasSuffix("row{\\i0}"))
        #expect(proposal.proposedText.replacingOccurrences(of: "\n", with: " ") == input.text)
        #expect(proposal.after.maxLineLength <= 42)

        // Tag text alone never makes a short visible line "too long".
        let tagged = Self.cue("{\\fnArial Black\\fs48\\c&H00FFFF&\\3c&H000000&}Short visible text that fits")
        #expect(SubtitleRewrapper.propose([tagged]).isEmpty)
    }

    @Test("ASS \\N breaks are kept as \\N and inline tags keep their position")
    func keepsASSBreakStyle() throws {
        let input = Self.cue("You {\\b1}never{\\b0} told me\\Nthat the whole city was going to burn down tonight")
        let proposal = try #require(SubtitleRewrapper.propose([input]).first)
        #expect(proposal.proposedText.contains("\\N"))
        #expect(!proposal.proposedText.contains("\n"))
        #expect(proposal.proposedText.contains("{\\b1}never{\\b0}"))
        #expect(Self.words(proposal.proposedText) == Self.words(input.text))
    }

    @Test("Signs, typesetting, positioned, moving and drawing events are never touched")
    func skipsSignsAndDrawings() {
        let long = "This is an extremely long sign line that would otherwise wrap"
        let inputs = [
            Self.cue(long, typeset: true),
            Self.cue(long, noise: true),
            Self.cue(long, locked: true),
            Self.cue("{\\pos(960,120)}" + long),
            Self.cue("{\\move(0,0,100,100)}" + long),
            Self.cue("{\\org(10,10)\\frz12}" + long),
            Self.cue("{\\p1}m 0 0 l 100 0 100 100 0 100{\\p0}" + long),
            Self.cue("- " + long + "\n- No."),
        ]
        #expect(SubtitleRewrapper.propose(inputs).isEmpty)
    }

    @Test("Clean dialogue produces zero proposals")
    func cleanInputIsUntouched() {
        let inputs = [
            Self.cue("Good morning."),
            Self.cue("I'll be waiting for you\nat the usual place tonight."),
            Self.cue("This single line is exactly fine as it is.", start: 5_000, end: 8_000),
        ]
        #expect(SubtitleRewrapper.propose(inputs).isEmpty)
    }

    @Test("Flash-fragment merging is off by default and opt-in when enabled")
    func mergeIsOptIn() throws {
        let first = Self.cue("Wait,", start: 10_000, end: 10_400, speaker: "Setsuna")
        let second = Self.cue("don't leave me here alone.", start: 10_480, end: 11_900, speaker: "setsuna ")
        #expect(SubtitleRewrapOptions().mergeShortSameZoneFragments == false)
        #expect(SubtitleRewrapper.propose([first, second]).isEmpty)

        let options = SubtitleRewrapOptions(mergeShortSameZoneFragments: true)
        let proposal = try #require(SubtitleRewrapper.propose([first, second], options: options).first)
        #expect(proposal.isMerge)
        #expect(proposal.cueIDs == [first.id, second.id])
        #expect(proposal.proposedText == "Wait, don't leave me here alone.")
        #expect(proposal.reasons == [.mergeFlash])
        #expect(proposal.startMs == 10_000)
        #expect(proposal.endMs == 11_900)
        #expect(proposal.after.charactersPerSecond <= 22)
    }

    @Test("Merges require same zone, same speaker, a short gap, a flash fragment and room to read")
    func mergeGuards() {
        let options = SubtitleRewrapOptions(mergeShortSameZoneFragments: true)
        let a = Self.cue("Wait,", start: 0, end: 400, speaker: "A")
        let otherSpeaker = Self.cue("don't go.", start: 450, end: 1_500, speaker: "B")
        let otherZone = Self.cue("don't go.", start: 450, end: 1_500, speaker: "A", top: true)
        let wideGap = Self.cue("don't go.", start: 600, end: 1_500, speaker: "A")
        let noFlash = Self.cue("Wait,", start: 0, end: 900, speaker: "A")
        let after = Self.cue("don't go.", start: 950, end: 2_000, speaker: "A")
        let tooFast = Self.cue("don't you dare leave me here all alone tonight.", start: 450, end: 900, speaker: "A")
        #expect(SubtitleRewrapper.propose([a, otherSpeaker], options: options).isEmpty)
        #expect(SubtitleRewrapper.propose([a, otherZone], options: options).isEmpty)
        #expect(SubtitleRewrapper.propose([a, wideGap], options: options).isEmpty)
        #expect(SubtitleRewrapper.propose([noFlash, after], options: options).isEmpty)
        #expect(SubtitleRewrapper.propose([a, tooFast], options: options).allSatisfy { !$0.isMerge })

        // A locked dual-speaker cue in between blocks a merge across it.
        let locked = Self.cue("- Hm?\n- Huh?", start: 410, end: 440, speaker: "A", locked: true)
        let close = Self.cue("don't go.", start: 450, end: 1_500, speaker: "A")
        #expect(SubtitleRewrapper.propose([a, locked, close], options: options).isEmpty)
    }

    @Test("The async entry point matches the synchronous result")
    func asyncMatchesSync() async throws {
        let inputs = [Self.cue("I never thought that we would meet again in a place like this one")]
        let asyncResult = try await SubtitleRewrapper.proposals(inputs)
        #expect(asyncResult == SubtitleRewrapper.propose(inputs))
    }

    /// Expected strings come from the pre-12-13 `FansubAutoTimingEngine` wrap/bisect.
    @Test("The shared timing-engine wrap is unchanged by the index refactor")
    func balancedWrapRegression() throws {
        #expect(FansubAutoTimingEngine.balancedWrap("I never thought that we would meet again in a place like this one")
            == "I never thought that we would\nmeet again in a place like this one")
        #expect(FansubAutoTimingEngine.balancedWrap("I really can't believe that you would actually do it")
            == "I really can't believe\nthat you would actually do it")
        #expect(FansubAutoTimingEngine.balancedWrap("Hello") == "Hello")

        // Too long for two lines: greedy 42-column fill + pairwise rebalance, as before.
        let long = "This is an absolutely enormous line that must be wrapped across several separate rows of subtitle text right here"
        let proposal = try #require(SubtitleRewrapper.propose([Self.cue(long, end: 9_000)]).first)
        #expect(Self.lines(proposal.proposedText) == [
            "This is an absolutely enormous line that", "must be wrapped across several separate", "rows of subtitle text right here",
        ])
    }
}
