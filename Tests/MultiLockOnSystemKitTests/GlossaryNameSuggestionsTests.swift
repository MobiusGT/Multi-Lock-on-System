import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20n-QA7 names for words that come close")
struct GlossaryNameSuggestionsTests {
    private static let words: Set<String> = Set("""
    ran may ten ken check come wait for me the gate is open hold at we have to go now what did you say he said not yoke choke echo courts court are in a man can die \
    hope where lamp and meet please our story i give gift no on plan here it with
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Like macOS, which takes every word in capitals for an acronym, and knows `Yoko` only with its capital.
    private static func isKnown(_ word: String) -> Bool {
        words.contains(word.lowercased()) || word == "Yoko" || (word.count > 1 && word == word.uppercased() && word != word.lowercased())
    }

    private static func resolver(_ names: [String] = ["Youko Hakuhouin", "Tamaki", "Rin", "Yuuki"], sheet: [String] = [], choices: [NameSpellingChoice] = []) -> GlossaryRomanizationResolver {
        GlossaryRomanizationResolver(
            glossary: names.map { ShowGlossaryEntry(term: $0) }, characters: sheet.map { CharacterSheetEntry(canonicalName: $0) }, choices: choices
        )
    }

    /// `Y ohko=Youko`
    private static func found(_ text: String, _ resolver: GlossaryRomanizationResolver = resolver()) -> [String] {
        resolver.misreadNames(in: text, isKnownWord: isKnown).map { "\($0.word.text)=\($0.names.map(\.text).joined(separator: "/"))" }
    }

    // MARK: Suggestions

    @Test("Every misread form finds its name, alone and in a line", arguments: [
        ("Yehko", "Youko"), ("Yehke", "Youko"), ("Yohke", "Youko"), ("Yohko", "Youko"), ("Yoko", "Youko"), ("Ychko", "Youko"), ("Hakuhoin", "Hakuhouin"),
        ("Hakuheuin", "Hakuhouin"), ("YEHKO", "YOUKO"), ("HAKUHOIN", "HAKUHOUIN"), ("Yuki", "Yuuki"), ("Y ohko", "Youko"), ("Y chko", "Youko"), ("Y ouko", "Youko"),
        ("Yoh ko", "Youko"), ("Y OHKO", "YOUKO"), ("Hakuho in", "Hakuhouin"), ("Haku houin", "Hakuhouin"),
    ])
    func misread(word: String, name: String) throws {
        let text = #"{\i1}Wait"# + ", \(word)-san!{\\i0} Where is \(word)'s lamp?"
        #expect(Self.found(text) == ["\(word)=\(name)", "\(word)=\(name)"])
        for place in Self.resolver().misreadNames(in: text, isKnownWord: Self.isKnown) {
            #expect((text as NSString).substring(with: place.word.range) == word && place.isSplit == word.contains(" "))
        }
        #expect(GlossarySpellcheckSupport.count(of: word, in: text) == 2)
        #expect(GlossarySpellcheckSupport.replacingAll(word, in: text, with: name) == text.replacing(word, with: name), "Tags, suffixes and endings stay")
        if !word.contains(" ") { #expect(Self.resolver().suggestions(for: word, isKnownWord: Self.isKnown).map(\.title) == ["\(name) (Glossary)"]) }
    }

    @Test("Words, short words and new names get no suggestion", arguments: [
        "Tensa", "Youre", "courts", "Courts", "COURTS", "YOURE", "Ran", "RAN", "May", "ran", "Zorvath", "Kaguya", "Ren", "Run", "Riu", "Tumaki",
        "Youko", "YOUKO", "youko", "Rin", "yehko",
    ])
    func left(word: String) {
        #expect(Self.found("Wait, \(word)-san!").isEmpty, "\(Self.found("Wait, \(word)-san!"))")
    }

    @Test("Two words that are both fine stay two words", arguments: [
        "I ran here", "A man can die", "Plan B in a story", "Youko in the lamp", "Tamaki a gift", "I don't", "Ten ken", "Where is Youko now", "Zorvath in a story", "5 ohko", "Y\\Nohko", "Y\nohko",
        "Y{\\i1} ohko",
    ])
    func pairs(text: String) {
        #expect(Self.found(text).allSatisfy { !$0.contains(" ") }, "\(Self.found(text))")
    }

    @Test("A name that is whole does not take the word after it")
    func wholeName() {
        #expect(Self.found("Give Hakuhoin a gift") == ["Hakuhoin=Hakuhouin"])
        #expect(Self.found("Yehko in the lamp") == ["Yehko=Youko"])
    }

    @Test("At most three names, the closest one first, from the Glossary and the Character Sheet")
    func ranks() {
        let resolver = Self.resolver(["Yohka", "Yohke", "Yohku"], sheet: ["Yohko", "Kagariya"])
        let names = resolver.suggestions(for: "Ychkc", isKnownWord: Self.isKnown)
        #expect(names.count == 3 && Set(names.prefix(2).map(\.text)) == ["Yohke", "Yohko"], "\(names)")
        #expect(names.first { $0.text == "Yohko" }?.source == .characterSheet)
        #expect(resolver.suggestions(for: "Ychkc", limit: 1, isKnownWord: Self.isKnown).count == 1)
        // Another spelling of a name is that name and no other one.
        #expect(Self.resolver(["Yuka", "Yuko", "Yuuko"]).suggestions(for: "Yuhko", isKnownWord: Self.isKnown).allSatisfy { ["Yuko", "Yuuko"].contains($0.text) })
    }

    @Test("Keep Both settles a pair in every case, and only that pair")
    func keepBoth() {
        let resolver = Self.resolver(choices: [NameSpellingChoice(spelling: "Youko", replaced: ["Yohko"], keepsBoth: true)])
        #expect(Self.found("Yohko, wait! YOHKO!", resolver).isEmpty && Self.found("Y ohko, wait!", resolver).isEmpty)
        #expect(Self.found("Yehko, wait!", resolver) == ["Yehko=Youko"])
    }

    @Test("Romaji lyrics have none, but a line with several misread names does")
    func lyrics() {
        #expect(Self.found("Yohko no koe ga kikoeru kana").isEmpty)
        #expect(Self.found("Yehko Hakuhoin, meet Zorvath") == ["Yehko=Youko", "Hakuhoin=Hakuhouin"])
        #expect(Self.found("Yehko, wait", GlossaryRomanizationResolver(glossary: [])).isEmpty)
    }

    @Test("Replace All takes the exact form only")
    func exactForm() {
        #expect(GlossarySpellcheckSupport.replacingAll("Yehko", in: "Yehko! YEHKO, yehko, Yehkora and Yehke", with: "Youko") == "Youko! YEHKO, yehko, Yehkora and Yehke")
        #expect(GlossarySpellcheckSupport.replacingAll("Y ohko", in: #"{\b1}Y ohko's{\b0} Yohko, MY ohko, Y ohkora"#, with: "Youko") == #"{\b1}Youko's{\b0} Yohko, MY ohko, Y ohkora"#)
        #expect(GlossarySpellcheckSupport.count(of: "KO KO", in: "KO KO KO") == 1)
        #expect(GlossarySpellcheckSupport.replacingAll("Ak1ra", in: "Ak1ra's lamp", with: "Akira") == "Akira's lamp")
    }

    @Test("OCR costs preserve overlapping groups and ligatures in both directions")
    func ocrCosts() {
        for (a, b) in [("h", "b"), ("h", "n"), ("0", "e"), ("1", "i"), ("arn", "am"), ("cl", "d"), ("vv", "w")] {
            #expect(GlossaryRomanizationResolver.confusionDistance(Array(a), Array(b)) == 0.3)
            #expect(GlossaryRomanizationResolver.confusionDistance(Array(b), Array(a)) == 0.3)
        }
        #expect(GlossaryRomanizationResolver.confusionDistance(["n"], ["b"]) == 1)
        #expect(GlossaryRomanizationResolver.confusionDistance([], ["a"]) == 1)
    }

    // MARK: Flags

    private struct Words: OCRWordChecker {
        func isKnownWord(_ word: String) -> Bool { GlossaryNameSuggestionsTests.isKnown(word) }
    }

    @Test("The OCR check names each of them once, also when the dictionary has nothing against the word", arguments: [
        ("YEHKO!", ["YEHKO"]), ("Where is Yoko?", ["Yoko"]), ("Y ohko-san, wait! Y ohko!", ["Y ohko"]), ("Yehko, meet Zorvath", ["Yehko", "Zorvath"]),
        ("Wait, Youko-san", []), ("Tamaki ran", []),
    ])
    func flags(text: String, words: [String]) {
        let resolver = Self.resolver(), suggester = GlossaryNameSuggester(resolver: resolver, isKnownWord: Self.isKnown)
        let check = OCRTextConfidence(vocabulary: resolver.vocabulary, words: Words(), names: suggester)
        #expect(check.misspelledWords(in: text) == words)
        #expect(check.findings(in: text).map(\.kind) == (words.isEmpty ? [] : [.possibleMisspelling]))
    }

    // MARK: Stage 3

    @Test("Stage 3 corrects by itself only what it did before")
    func automatic() {
        let resolver = Self.resolver()
        for text in ["Yehko, wait!", "Yehke, wait!", "Yohke, wait!", "Y ohko, wait!", "Y chko, wait!", "Hakuhoin, wait!", "Yohko, wait!", "YEHKO!", "Youre here."] {
            #expect(resolver.corrected(text, isKnownWord: Self.isKnown) == nil, "\(text)")
        }
        #expect(resolver.corrected("Ychko, wait!", isKnownWord: Self.isKnown) == "Youko, wait!")
        #expect(resolver.finding(for: "Hakuhoin", isKnownWord: Self.isKnown) == .alternate(of: "Hakuhouin"))
    }
}
