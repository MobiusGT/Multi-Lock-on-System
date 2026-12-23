import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18d Glossary-aware spell check and punctuation underlines")
struct GlossarySpellcheckSupportTests {
    private static let vocabulary = SpellingVocabulary(
        glossary: [
            ShowGlossaryEntry(term: "Yohko", readingOrAlias: "Yoko"), ShowGlossaryEntry(term: "Kagariya Kiko"), ShowGlossaryEntry(term: "Yoshi"),
        ],
        characters: [CharacterSheetEntry(canonicalName: "Haruka Amane", aliases: ["Haru"]), CharacterSheetEntry(canonicalName: "Yohko")]
    )

    private static func words(_ text: String) -> [String] { GlossarySpellcheckSupport.words(in: text).map(\.text) }

    /// What is underlined when the dictionary knows none of the words of the line.
    private static func underlined(
        _ text: String, misspelled: Set<String>? = nil, vocabulary: SpellingVocabulary = vocabulary, dismissed: Set<String> = [], isSign: Bool = false
    ) -> [String] {
        GlossarySpellcheckSupport.squiggles(
            in: text, misspelled: misspelled ?? Set(words(text)), vocabulary: vocabulary, dismissedRuleIDs: dismissed, isSign: isSign
        ).map { (text as NSString).substring(with: $0.range) }
    }

    // MARK: - Words

    @Test("Names of the Glossary and the Character Sheet are never underlined, in any case and with a possessive ending")
    func excludesNames() {
        let names = ["Yohko", "Yohko's", "yohko", "YOHKO", "YOHKO’S", "Yoko", "Kagariya", "Kiko", "Haruka", "Haru's", "Amane"]
        #expect(names.allSatisfy(Self.vocabulary.contains))
        #expect(Self.underlined(names.joined(separator: " ")).isEmpty)
        #expect(!Self.vocabulary.contains("Ychko") && !Self.vocabulary.contains("Yohk") && !SpellingVocabulary().contains("Yohko"))
        #expect(Self.underlined("Yohko's lamp, Ychko's lamp", misspelled: ["Yohko", "Ychko"]) == ["Ychko"], "The ending is not part of the word")
    }

    @Test("Only words of an alphabet are checked, and they keep their place in the line", arguments: [
        ("Where is Yohko?", ["Where", "is", "Yohko"]),
        (#"{\i1}Stay{\i0} <b>here</b>"#, ["Stay", "here"]),
        ("Akari-san! Haru-kun.", ["Akari", "Haru"]),
        ("Th-that isn't… well-known", ["that", "isn't", "well", "known"]),
        ("I am A 5th R2D2 in 1990", ["am", "in"]),
        ("Mail me@example.com or see example.com, #tag", ["Mail", "or", "see"]),
        ("灯さん、待って！ OK", ["OK"]),
        ("rock 'n' roll, y'all's", ["rock", "roll", "y'all"]),
    ])
    func findsWords(_ text: String, _ expected: [String]) {
        #expect(Self.words(text) == expected)
        for word in GlossarySpellcheckSupport.words(in: text) {
            #expect((text as NSString).substring(with: word.range) == word.text)
        }
    }

    // MARK: - Suggestions

    @Test("Ychko finds Yohko in the Glossary, the closest name comes first, and a far one never does")
    func ranksNames() {
        let titles = { (word: String) in Self.vocabulary.suggestions(for: word).map(\.title) }
        #expect(titles("Ychko") == ["Yohko (Glossary)"] && titles("Ychko's") == ["Yohko (Glossary)"])
        #expect(titles("Yohsi").first == "Yoshi (Glossary)", "Two swapped letters are one mistake")
        #expect(titles("YCHKO") == ["YOHKO (Glossary)"])
        #expect(titles("Harukka") == ["Haruka (Character Sheet)"])
        #expect(titles("lantern").isEmpty && titles("Yo").isEmpty)
        // A reading is right, but the term is what the show uses.
        #expect(!titles("Yokko").contains { $0.hasPrefix("Yoko ") } && titles("Yokko").contains("Yohko (Glossary)"))
        #expect(SpellingSuggestion(text: "receive", source: .dictionary).title == "receive")
    }

    @Test("The edit distance counts a swap of neighbors as one", arguments: [
        ("yohko", "yohko", 0), ("ychko", "yohko", 1), ("yohok", "yohko", 1), ("yoko", "yohko", 1), ("", "abc", 3), ("abc", "", 3), ("kitten", "sitting", 3),
    ])
    func editDistance(_ lhs: String, _ rhs: String, _ distance: Int) {
        #expect(GlossarySpellcheckSupport.editDistance(Array(lhs), Array(rhs)) == distance)
    }

    // MARK: - Punctuation

    @Test("Punctuation in the wrong place is underlined with its fix", arguments: [
        ("Hello , world", " , ", ", ", "Hello, world"),
        ("Really ?", " ?", "?", "Really?"),
        ("Stop !", " !", "!", "Stop!"),
        ("Wait :", " :", ":", "Wait:"),
        ("Yes ; no", " ; ", "; ", "Yes; no"),
        ("Go.Now", ".N", ". ", "Go. Now"),
    ])
    func findsPunctuation(_ text: String, _ marked: String, _ replacement: String, _ fixed: String) throws {
        let spans = SubtitleHygieneEngine.punctuationSpans(in: text)
        let span = try #require(spans.first)
        #expect(spans.count == 1 && (text as NSString).substring(with: span.range) == marked)
        #expect(span.replacement == replacement && span.fixedText == fixed)
        #expect(Self.underlined(text, misspelled: []) == [marked])
        #expect(SubtitleHygieneEngine.punctuationSpans(in: fixed).isEmpty, "Nothing is left to fix")
        #expect(Self.underlined(text, misspelled: [], dismissed: [span.rule.rawValue]).isEmpty)
        #expect(Self.underlined(text, misspelled: [], isSign: true).isEmpty, "Signs are typeset by hand")
    }

    @Test("Casual dialogue is never marked", arguments: [
        "Gonna go, y'know?", "W-Wait!", "Huh?!", "...what?", "Well... no.", "No way!!", "— Who?", "\"Go,\" she said.", "Mr. Sato? U.S. Army.",
        "At 7:30 p.m.", "1,000 yen", "ain't nobody here", "So. Yeah.", "me and him was late", "“Wait.”",
    ])
    func leavesDialogueAlone(_ text: String) {
        #expect(SubtitleHygieneEngine.punctuationSpans(in: text).isEmpty)
        #expect(Self.underlined(text, misspelled: []).isEmpty)
    }

    @Test("Words and punctuation in one line are listed in reading order, with tags around them")
    func mixes() throws {
        let text = #"{\an8}Ychko , wait for Yohko ?"#
        let squiggles = GlossarySpellcheckSupport.squiggles(in: text, misspelled: ["Ychko", "Yohko"], vocabulary: Self.vocabulary)
        #expect(squiggles.map(\.isSpelling) == [true, false, false])
        #expect(squiggles.map { (text as NSString).substring(with: $0.range) } == ["Ychko", " , ", " ?"])
        guard case .punctuation(let span) = squiggles[1].kind else { throw CancellationError() }
        #expect(span.fixedText == #"{\an8}Ychko, wait for Yohko ?"#, "One fix changes one place")
    }

    @Test("18h: karaoke keeps its punctuation underlined, but none of its words")
    func karaoke() {
        let text = "Hoshi o tsukamu , yume e", misspelled: Set = ["Hoshi", "tsukamu", "yume"]
        func marks(_ isKaraoke: Bool, dismissed: Set<String> = []) -> [String] {
            GlossarySpellcheckSupport.squiggles(
                in: text, misspelled: misspelled, vocabulary: Self.vocabulary, dismissedRuleIDs: dismissed, isKaraoke: isKaraoke
            )
            .map { (text as NSString).substring(with: $0.range) }
        }
        #expect(marks(false) == ["Hoshi", "tsukamu", " , ", "yume"])
        #expect(marks(true) == [" , "])
        #expect(marks(true, dismissed: Set(SubtitleHygieneRule.allCases.map(\.rawValue))).isEmpty)
    }

    // MARK: - Language

    @Test("The dictionary follows the language of the lines, and is English while they say too little", arguments: [
        (["Akari, wait! The storeroom is locked.", #"{\an8}Who has the key?"#, "It can't be helped, so we leave at dawn."], "en"),
        (["¡Akari, espera! El almacén está cerrado.", "¿Quién tiene la llave?", "No hay remedio, así que salimos al amanecer."], "es"),
        (["Akari, attends ! La réserve est fermée.", "Qui a la clé ?", "On n'y peut rien, alors nous partons à l'aube."], "fr"),
        (["O armazém está trancado.", "Quem é que tem a chave?", "Não há nada a fazer, então saímos ao amanhecer."], "pt_BR"),
        (["¡Espera!", "¿Quién?"], "en"),
        (["灯さん、待って！", "鍵はもう無い。"], "en"),
        ([], "en"),
    ])
    func findsLanguage(lines: [String], language: String) {
        #expect(GlossarySpellcheckSupport.language(of: lines, among: ["en", "en_GB", "es", "fr", "id", "ko", "pt_BR", "pt_PT"]) == language)
    }

    // MARK: - Corrections

    @Test("A correction changes one word, keeps its ending and refuses a line that has changed since")
    func replacesOne() throws {
        let text = "Ychko's lamp. Ychko?", words = GlossarySpellcheckSupport.words(in: text).filter { $0.text == "Ychko" }
        #expect(words.count == 2)
        #expect(GlossarySpellcheckSupport.replacing(words[0], in: text, with: "Yohko") == "Yohko's lamp. Ychko?")
        #expect(GlossarySpellcheckSupport.replacing(words[1], in: text, with: "Yohko") == "Ychko's lamp. Yohko?")
        #expect(GlossarySpellcheckSupport.replacing(words[1], in: "Short", with: "Yohko") == nil)
        #expect(GlossarySpellcheckSupport.replacing(words[0], in: "Haruka's lamp. Ychko?", with: "Yohko") == nil)
    }

    @Test("Replace All changes whole words with the same spelling only, and is offered from the second one on")
    func replacesAll() {
        #expect(GlossarySpellcheckSupport.replacingAll("Ychko", in: "Ychko! Ychko's ychko Ychkora", with: "Yohko") == "Yohko! Yohko's ychko Ychkora")
        #expect(GlossarySpellcheckSupport.replacingAll("Ychko", in: "Ychkora only", with: "Yohko") == nil)
        var count = MisspellingCount()
        count.add(GlossarySpellcheckSupport.count(of: "Ychko", in: "Where is Ychko?"))
        #expect(!count.offersReplaceAll && count.occurrences == 1)
        count.add(GlossarySpellcheckSupport.count(of: "Ychko", in: "Nobody"))
        #expect(!count.offersReplaceAll && count.lines == 1)
        count.add(GlossarySpellcheckSupport.count(of: "Ychko", in: "Ychko and Ychko"))
        #expect(count.offersReplaceAll && count.occurrences == 3)
        #expect(count.replaceAllTitle(for: "Ychko") == "Replace All “Ychko” (2 lines)")
        var twice = MisspellingCount()
        twice.add(2)
        #expect(twice.replaceAllTitle(for: "Ychko") == "Replace All “Ychko” (1 line)" && twice.offersReplaceAll)
    }
}
