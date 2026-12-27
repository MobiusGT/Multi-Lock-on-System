import Foundation
import FoundationModels

public enum AppleTextError: LocalizedError, Equatable, Sendable {
    case guardrail, context, assets, language, busy, invalidOutput, unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .guardrail: "Apple Intelligence declined this content. Review the source lines or choose another text engine."
        case .context: "The subtitles and glossary exceed the on-device context window. Shorten the input or choose another engine."
        case .assets: "The on-device model is unavailable. Check Apple Intelligence in System Settings and wait for downloads to finish."
        case .language: "Apple Intelligence cannot process this language. Choose another text engine."
        case .busy: "Apple Intelligence is busy. Wait a moment and try again."
        case .invalidOutput: "Apple Intelligence returned invalid subtitle text. Review the source and try again."
        case .unavailable(let detail): detail
        }
    }

    public static func map(_ error: any Error) -> any Error {
        switch error {
        case LanguageModelError.guardrailViolation, LanguageModelError.refusal: Self.guardrail
        case LanguageModelError.contextSizeExceeded: Self.context
        case SystemLanguageModel.Error.assetsUnavailable: Self.assets
        case LanguageModelError.unsupportedLanguageOrLocale: Self.language
        case LanguageModelError.rateLimited, LanguageModelError.timeout, LanguageModelSession.Error.concurrentRequests: Self.busy
        case is GeneratedContent.ParsingError: Self.invalidOutput
        default: error
        }
    }
}

public enum AppleSubtitleText {
    public static let hepburn = """
        Romanize Japanese in ASCII Modified Hepburn only. Use shi, chi, tsu, fu, j, particles wa/e/o, \
        ou/uu/ei for long vowels, n' before vowels or y, tch for doubled ch. No macrons or foreign spellings.
        """

    /// Never split a cue. A single large cue is checked against the actual token budget before generation.
    public static func batches(_ lines: [String], limit: Int = 6) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        var bytes = 0
        for (index, line) in lines.enumerated() {
            if index > start && (index - start >= min(6, max(1, limit)) || bytes + line.utf8.count > 1_400) {
                ranges.append(start..<index)
                start = index
                bytes = 0
            }
            bytes += line.utf8.count
        }
        if start < lines.count { ranges.append(start..<lines.count) }
        return ranges
    }

    public static func validated(_ text: String, ascii: Bool = false) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(/[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\p{Bopomofo}]/),
              !ascii || value.utf8.allSatisfy({ $0 < 128 }) else { throw AppleTextError.invalidOutput }
        return value
    }

    /// The independent deterministic option uses the Mac's word dictionary for kanji,
    /// retaining the same kana and particle rules used by the waveform lane.
    /// `names` are the readings of the Show Glossary (`glossaryReadings`), and count where a name stands as its own words.
    public static func dictionaryReading(_ text: String, language: String, names: [String: String] = [:]) throws -> String {
        let locale = Locale(identifier: STTLanguageHintHelper.bcp47(language) ?? language)
        let source = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(nil, source, CFRange(location: 0, length: source.length),
                                                       kCFStringTokenizerUnitWord, locale as CFLocale) else {
            throw AppleTextError.language
        }
        var tokens: [(range: NSRange, reading: String?)] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let reading = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
            tokens.append((NSRange(location: range.location, length: range.length), reading))
        }
        let longest = names.keys.map(\.utf16.count).max() ?? 0
        func name(at index: Int) -> (romaji: String, next: Int)? {
            let start = tokens[index].range.location
            var found: (String, Int)?
            for last in tokens.indices[index...] {
                let end = tokens[last].range.upperBound
                guard end - start <= longest else { break }
                guard let romaji = names[source.substring(with: NSRange(location: start, length: end - start))] else { continue }
                // One kanji beside another is part of a longer word: 光 in 光通信.
                if end - start == 1, isHan(source, start), isHan(source, start - 1) || isHan(source, end) { continue }
                found = (romaji, last + 1)
            }
            return found
        }
        var words: [String] = []
        var geminate = false
        var index = 0
        while index < tokens.count {
            if let known = name(at: index) {
                words.append(known.romaji)
                (index, geminate) = (known.next, false)
                continue
            }
            let word = source.substring(with: tokens[index].range), reading = tokens[index].reading
            index += 1
            var roman = KanaHepburn.romanize(word: word) ?? reading ?? word
            if geminate, let first = roman.first, !"aeioun".contains(first) {
                roman = (roman.hasPrefix("ch") ? "t" : String(first)) + roman
            }
            geminate = word.hasSuffix("っ") || word.hasSuffix("ッ")
            if roman.hasSuffix("~tsu") { roman.removeLast(4) }
            if !roman.isEmpty { words.append(roman) }
        }
        guard !words.isEmpty else { return "" }
        return try validated(words.joined(separator: " ").folding(options: .diacriticInsensitive, locale: locale), ascii: true)
    }

    private static func isHan(_ text: NSString, _ index: Int) -> Bool {
        guard index >= 0, index < text.length, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
        return scalar.properties.isIdeographic
    }

    /// Romaji for the Japanese names of a Show Glossary, by the rules of `glossary_readings` in the worker's `hepburn.py`:
    /// a reading in kana or Hepburn counts, and the term itself only for people, because other terms are translations.
    public static func glossaryReadings(_ glossary: [WorkerGlossaryTerm]) -> [String: String] {
        let hepburn = /(?i)(?:(?:kk|gg|ss|tt|pp|tch|ssh|tts|ch|sh|ts|[kgnhbpmr]y|[kgsztdnhbpmrjfwyv])?[aiueo]|n'?|[ -])+/
        let japanese = /[\p{Han}々ぁ-ゖァ-ヺー\s・=]+/, kanaOnly = /[ぁ-ゖァ-ヺー\s・=]+/
        func pieces(_ text: String) -> [String] {
            text.precomposedStringWithCompatibilityMapping.split { "/,、;|()[]【】「」".contains($0) }
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        func sound(_ romaji: String) -> String {
            romaji.lowercased().filter { $0.isASCII && $0.isLetter }
                .replacing(/o[uo]/, with: "o").replacing("uu", with: "u")
        }
        func known(_ surface: String) -> String { (try? dictionaryReading(surface, language: "jpn")) ?? "" }

        var readings: [String: String] = [:]
        for entry in glossary {
            let category = entry.category.lowercased(), isPerson = ["", "name", "character", "person"].contains(category)
            let term = pieces(entry.term), reading = pieces(entry.reading)
            let kana = (reading + term).first { $0.wholeMatch(of: kanaOnly) != nil }
            let latin = (reading + (isPerson ? term : [])).lazy
                .map { $0.folding(options: .diacriticInsensitive, locale: nil) }.first { $0.wholeMatch(of: hepburn) != nil }
            for surface in term + reading where surface.wholeMatch(of: japanese) != nil {
                let hasKanji = surface.contains(/\p{Han}/)
                guard hasKanji || surface.count > 1 else { continue }
                func parts(_ text: String) -> [String] { text.split { $0.isWhitespace || "・=".contains($0) }.map(String.init) }
                let words = parts(surface)
                var order: [String]
                if let own = hasKanji ? kana : surface {
                    order = parts(own).compactMap(KanaHepburn.romanize(word:))
                } else if let latin {
                    order = latin.split(separator: " ").map(String.init)
                    let heard = (words.count == 2 ? words : [words.joined()]).map { sound(known($0)) }
                    // Cast lists write the given name first, and Japanese writes it last.
                    if isPerson, order.count == 2, let first = heard.first, let last = heard.last,
                       !first.hasPrefix(sound(order[0])) || !last.hasSuffix(sound(order[1])),
                       first.hasPrefix(sound(order[1])) || last.hasSuffix(sound(order[0])) { order.reverse() }
                    // The dictionary keeps the long vowels that a name in English drops: Toukyou for Tokyo.
                    if order.count == words.count {
                        order = zip(words, order).map { word, romaji in sound(known(word)) == sound(romaji) ? known(word).replacing(" ", with: "") : romaji }
                    }
                } else { continue }
                guard !order.isEmpty else { continue }
                if category != "term" { order = order.map { $0.prefix(1).uppercased() + $0.dropFirst() } }
                let whole = order.joined(separator: " ")
                for (word, romaji) in order.count == words.count ? Array(zip(words, order)) : [] where readings[word] == nil { readings[word] = romaji }
                for joined in [words.joined(), words.joined(separator: "・")] where readings[joined] == nil { readings[joined] = whole }
            }
        }
        return readings
    }
}
