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
    public static func dictionaryReading(_ text: String, language: String) throws -> String {
        let locale = Locale(identifier: STTLanguageHintHelper.bcp47(language) ?? language)
        let source = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(nil, source, CFRange(location: 0, length: source.length),
                                                       kCFStringTokenizerUnitWord, locale as CFLocale) else {
            throw AppleTextError.language
        }
        var words: [String] = []
        var geminate = false
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let word = source.substring(with: NSRange(location: range.location, length: range.length))
            let reading = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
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
}
