import AppKit
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// Romaji and cut syllables are no spelling mistakes, but a space in front of a comma is still one.
@Suite("18h Karaoke and spelling", .serialized, .onScreen)
@MainActor
struct KaraokeSpellingTests {
    private static let romaji = "Hoshi o tsukamu , yume no naka e"
    private static let dialogue = [
        "I thought you already knew about the harbor.", "Couldn't they find another way through the station?",
        "We should leave before everybody wakes up.", "The Zxyvortex is waiting behind the bridge.",
    ]

    private let dictionary = SpellingDictionary(
        unknown: { words, _ in words.filter { ["Hoshi", "tsukamu", "yume", "naka", "Zxyvortex"].contains($0) } },
        guesses: { _, _ in [] }, languages: { ["en"] }
    )

    /// The song is the first line.
    private func page(_ layout: STTCompareLayoutMode = .cards) throws -> Page {
        let lines = [Self.romaji] + Self.dialogue, page = try Page(lines: lines.count, layout: layout)
        for (cue, line) in zip(page.cues, lines) { (cue.engineAText, cue.engineBText, cue.editedText, cue.sttEnglish) = (line, line, line, "Transcript") }
        try page.container.mainContext.save()
        page.model.spellingDictionary = dictionary
        page.show(STTComparePage())
        return page
    }

    /// The underlined parts of a line, as its text box draws them.
    private func marks(_ page: Page, _ text: String) -> [String] {
        page.views(SubtitleField.self, in: page.window.contentView).first { $0.stringValue == text }.map { field in
            let shown = field.attributedStringValue
            var parts: [String] = []
            shown.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: shown.length)) { style, range, _ in
                if style != nil { parts.append((text as NSString).substring(with: range)) }
            }
            return parts
        } ?? []
    }

    @Test("Every way to tag karaoke takes the red underlines away at once, and taking it off brings them back", arguments: STTCompareLayoutMode.allCases)
    func underlines(_ layout: STTCompareLayoutMode) async throws {
        let page = try page(layout), model = page.model, song = page.cues[0], all = ["Hoshi", "tsukamu", " , ", "yume", "naka"]
        defer { page.close() }
        try await page.wait("The song is underlined") { marks(page, Self.romaji) == all }

        // The translation of a song is dialogue like any other.
        for (tag, label) in [(LineTag.op, "Opening"), (.ed, "Ending")] {
            model.setTag(tag, true, on: [song.uid])
            #expect(song.song.label == "\(label) Translation")
            try await page.settle()
            #expect(marks(page, Self.romaji) == all, "\(label) alone changes nothing")
            model.setTag(.karaoke, true, on: [song.uid])
            #expect(song.song.label == "\(label) Karaoke")
            try await page.wait("Only the comma of the \(label) stays") { marks(page, Self.romaji) == [" , "] }
            model.setTag(.karaoke, false, on: [song.uid])
            try await page.wait("The words of the \(label) are back") { marks(page, Self.romaji) == all }
        }
        model.setTag(.ed, false, on: [song.uid])

        // Several lines at once.
        let last = page.cues[4]
        try await page.wait("The name is underlined") { marks(page, last.editedText) == ["Zxyvortex"] }
        model.setTag(.karaoke, true, on: [song.uid, last.uid])
        #expect(song.song.label == "Karaoke")
        try await page.wait("Both lines are clear") { marks(page, Self.romaji) == [" , "] && marks(page, last.editedText).isEmpty }
        model.setTag(.karaoke, false, on: [song.uid, last.uid])
        try await page.wait("Both lines are back") { marks(page, Self.romaji) == all && marks(page, last.editedText) == ["Zxyvortex"] }
    }

    @Test("The gallery and the full frame leave karaoke alone too")
    func stage() async throws {
        let page = try page(), model = page.model, song = page.cues[0]
        defer { page.close() }
        model.setTag(.karaoke, true, on: [song.uid])
        model.setTag(.op, true, on: [song.uid])
        model.selectedCueUID = song.uid
        model.sttCompareMode = .gallery
        page.show(STTComparePage())
        try await page.wait("The gallery marks only the comma") { marks(page, Self.romaji) == [" , "] }
        model.setTag(.karaoke, false, on: [song.uid])
        try await page.wait("And the words again") { marks(page, Self.romaji).count == 5 }
    }

    @Test("A dismissed comma stays dismissed on a karaoke line")
    func dismisses() async throws {
        let page = try page(), song = page.cues[0], index = SpellcheckIndex(dictionary: dictionary)
        defer { page.close() }
        song.song = SongTag(section: .ed, isKaraoke: true)
        await index.refresh(page.cues, model: page.model)
        let comma = try #require(index.squiggles(of: song).first)
        #expect(index.squiggles(of: song).count == 1 && !comma.isSpelling)
        guard case .punctuation(let span) = comma.kind else { return }
        page.model.dismissHygiene(uid: song.uid, rule: span.rule)
        #expect(index.squiggles(of: song).isEmpty)
    }

    @Test("Flagged Review never lists a karaoke line for its words, and lists it again without the tag")
    func unknownTerms() throws {
        let page = try page(), model = page.model, song = page.cues[0], other = page.cues[4], job = song.jobUID
        defer { page.close() }
        func isFlagged(_ cue: SubtitleCue) -> Bool { cue.flagReasons.contains(CueFlagReason.unknownTerm.rawValue) }
        func count() -> Int { model.fetchJob(uid: job)?.flaggedCount ?? -1 }

        model.setTag(.op, true, on: [song.uid])
        model.runStage3Cleanup(for: job)
        #expect(isFlagged(song) && isFlagged(other) && !model.unknownTermsForCue(song).isEmpty)
        let flagged = count()

        // At once, and without another cleanup.
        model.setTag(.karaoke, true, on: [song.uid])
        #expect(!isFlagged(song) && !song.isFlagged && model.unknownTermsForCue(song).isEmpty)
        #expect(isFlagged(other) && model.unknownTermsForCue(other) == ["Zxyvortex"])
        #expect(count() == flagged - 1)
        model.updateFlaggedCount(for: job)
        #expect(count() == flagged - 1, "The count of the store agrees")

        model.setTag(.karaoke, false, on: [song.uid])
        #expect(isFlagged(song) && count() == flagged)

        for tag in [SongTag(section: .op, isKaraoke: true), SongTag(section: .ed, isKaraoke: true), SongTag(isKaraoke: true)] {
            song.song = tag
            model.runStage3Cleanup(for: job)
            #expect(!song.flagReasonsRaw.contains(CueFlagReason.unknownTerm.rawValue), "\(tag.label ?? "")")
            #expect(isFlagged(other))
        }
    }
}
