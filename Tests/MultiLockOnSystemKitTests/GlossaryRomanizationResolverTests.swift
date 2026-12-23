import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18e garbled names and names with two spellings")
struct GlossaryRomanizationResolverTests {
    private static let words: Set<String> = Set(
        "ran may ten ken check come wait for me the gate is open hold at we have to go now what did you say captain is here he said that hope she can make it and not me yoke choke echo".split(separator: " ").map(String.init)
    )
    private static func isKnown(_ word: String) -> Bool { words.contains(word) }

    private static func resolver(_ names: String..., choices: [NameSpellingChoice] = []) -> GlossaryRomanizationResolver {
        GlossaryRomanizationResolver(glossary: names.map { ShowGlossaryEntry(term: $0) }, choices: choices)
    }

    @Test("OCR damage becomes the listed name", arguments: [
        ("Ychko", "Youko"), ("Ychke", "Youko"), ("YCHKO", "YOUKO"), ("Kagarlya", "Kagariya"), ("Ak1ra", "Akira"),
        ("Clairnont", "Clairmont"), ("Shlnjiro", "Shinjirou"), ("Saclaka", "Sadaka"),
    ])
    func garbled(word: String, name: String) {
        let resolver = Self.resolver("Youko Asagiri", "Kagariya", "Akira", "Clairmont", "Shinjirou", "Sadaka")
        #expect(resolver.finding(for: word, isKnownWord: Self.isKnown) == .correction(name))
        #expect(resolver.corrected("Wait for \(word)!", isKnownWord: Self.isKnown) == "Wait for \(name)!")
    }

    @Test("Another valid romanization is only asked about", arguments: [
        ("Yohko", "Youko"), ("Yoko", "Youko"), ("Yōko", "Youko"), ("Susumu", "Susumuu"), ("Sinji", "Shinji"), ("Keiko", "Kēko"), ("Hujita", "Fujita"),
        ("Kitiro", "Kichirou"), ("Shimpei", "Shinpei"), ("Jun'ichi", "Junichi"), ("Tutomu", "Tsutomu"),
    ])
    func alternate(word: String, name: String) {
        let resolver = Self.resolver(name)
        #expect(resolver.finding(for: word, isKnownWord: Self.isKnown) == .alternate(of: name))
        #expect(resolver.corrected("Wait for \(word).", isKnownWord: Self.isKnown) == nil)
    }

    @Test("English words are never changed or asked about", arguments: ["ran", "may", "ten", "check", "come", "ken", "Ran", "May", "Ten", "Check", "Come", "Ken", "Choke", "Echo"])
    func englishWords(word: String) {
        // With and without a dictionary that knows them.
        let resolver = Self.resolver("Ran", "Mai", "Ken", "Ren", "Cheko", "Kome", "Youko", "Eiko", "Tan")
        #expect(resolver.finding(for: word, isKnownWord: Self.isKnown) == nil)
        if !["Echo"].contains(word) { #expect(resolver.finding(for: word, isKnownWord: { _ in false }) == nil) }
        #expect(resolver.corrected("We \(word) now.", isKnownWord: Self.isKnown) == nil)
    }

    @Test("A name that is not on the list stays, and so do two equally close ones")
    func otherNames() {
        let resolver = Self.resolver("Akane", "Kagura", "Hibiki")
        for word in ["Akano", "Kagero", "Hikari", "Kaguya", "Lingam", "Ychko"] {
            #expect(resolver.finding(for: word, isKnownWord: Self.isKnown) == nil, "\(word)")
        }
        #expect(Self.resolver("Miro", "Mire").finding(for: "Mirc", isKnownWord: Self.isKnown) == nil, "either one")
        #expect(Self.resolver().corrected("Wait for Ychko.", isKnownWord: Self.isKnown) == nil)
    }

    @Test("Tags stay, every garbled name of a line is corrected, and romaji lyrics are left alone")
    func lines() {
        let resolver = Self.resolver("Youko", "Hikaru")
        #expect(resolver.corrected(#"{\i1}Ychko{\i0}'s here,\NYchke!"#, isKnownWord: Self.isKnown) == #"{\i1}Youko{\i0}'s here,\NYouko!"#)
        #expect(resolver.corrected("Ychko no koe ga kikoeru", isKnownWord: Self.isKnown) == nil)
        #expect(resolver.conflicts(in: ["Yohko no koe ga kikoeru"], isKnownWord: Self.isKnown).isEmpty)
    }

    @Test("A conflict is counted, settled by the choice, and followed in the next episode")
    func choice() {
        let lines = ["Yohko, wait for me!", "Is Yohko here?", "YOHKO!", "Hold the gate, Ychko."]
        #expect(Self.resolver("Youko").conflicts(in: lines, isKnownWord: Self.isKnown) == [NameSpellingConflict(inSubtitles: "Yohko", listed: "Youko", lines: 3)])

        // "Use Youko": the subtitles follow the list.
        let listed = Self.resolver("Youko", choices: [NameSpellingChoice(spelling: "Youko", replaced: ["Yohko"])])
        #expect(listed.conflicts(in: lines, isKnownWord: Self.isKnown).isEmpty)
        #expect(lines.map { listed.corrected($0, isKnownWord: Self.isKnown) ?? $0 } == ["Youko, wait for me!", "Is Youko here?", "YOUKO!", "Hold the gate, Youko."])

        // "Use Yohko": the list follows the subtitles, and garbled ones become that spelling.
        let subs = Self.resolver("Yohko", choices: [NameSpellingChoice(spelling: "Yohko", replaced: ["Youko"])])
        #expect(subs.conflicts(in: lines + ["Youko is here."], isKnownWord: Self.isKnown).isEmpty)
        #expect(subs.corrected("Youko and Ychko.", isKnownWord: Self.isKnown) == "Yohko and Yohko.")

        // Two people whose names sound alike.
        let both = Self.resolver("Youko", choices: [NameSpellingChoice(spelling: "Youko", replaced: ["Yohko"], keepsBoth: true)])
        #expect(both.conflicts(in: lines, isKnownWord: Self.isKnown).isEmpty && both.corrected(lines[0], isKnownWord: Self.isKnown) == nil)

        // Somebody changed the Glossary after that. The Glossary wins.
        let changed = Self.resolver("Youko", choices: [NameSpellingChoice(spelling: "Yohko", replaced: ["Youko"])])
        #expect(changed.corrected("Youko is here.", isKnownWord: Self.isKnown) == nil)
    }

    @Test("The menu of an underlined word suggests the name in the listed romanization")
    func suggestions() {
        let vocabulary = SpellingVocabulary(glossary: [ShowGlossaryEntry(term: "Youko"), ShowGlossaryEntry(term: "Kagariya")])
        for word in ["Ychko", "Ychke", "Yohko"] {
            #expect(vocabulary.suggestions(for: word).first?.title == "Youko (Glossary)", "\(word)")
        }
        #expect(vocabulary.suggestions(for: "window").isEmpty)
    }

    @Test("The cleanup of OCR text gives a name its capital, but never a word that is written small")
    func cleanupKeepsWords() {
        let glossary = ["Ran", "Mai", "Celestial Being", "Hope"].map { ShowGlossaryEntry(term: $0) }
        func clean(_ text: String) -> String { SubtitleCleanupEngine.cleanText(text, glossary: glossary, isDictionaryWord: ["hope"].contains) }
        #expect(clean("They ran, and I hope so.") == "They ran, and I hope so.")
        #expect(clean("mai and Ran met the CeIestial Being.") == "Mai and Ran met the Celestial Being.")
    }
}
