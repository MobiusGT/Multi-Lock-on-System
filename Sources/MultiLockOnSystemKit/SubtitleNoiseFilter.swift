import Foundation

/// One line of text Vision read inside a Crop Zone.
public struct RecognizedSubtitleLine: Equatable, Sendable {
    public var text: String
    public var confidence: Double
    /// Top-left position inside the Crop Zone (`0...1`).
    public var box: NormalizedTextBox

    public init(text: String, confidence: Double, box: NormalizedTextBox) {
        self.text = text
        self.confidence = confidence
        self.box = box
    }
}

/// Separates subtitle text from what OCR reads into artwork, film grain and credits.
///
/// Every rule is conservative. Numbers, exclamations, speaker dashes, stutters, music notes, ellipses and any
/// Japanese, Chinese or Korean text always count as subtitles.
public enum SubtitleNoiseFilter: Sendable {
    /// Text on screen for less than this is grain or a scene cut. Nobody can read it.
    public static let minimumDurationMs = 120

    // MARK: - Whole text

    /// Removes junk lines around real dialogue, such as `"x=WJ"` or `"- *"`, and stray symbols after it.
    /// Text without one real line is returned unchanged. Check it with `isNoise`.
    public static func sanitized(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let isReal = lines.map { !isJunkLine($0) }
        guard isReal.contains(true) else { return text }
        var kept: [String] = []
        for (index, line) in lines.enumerated() {
            if isReal[index] || line.trimmed.isEmpty {
                kept.append(isReal[index] ? withoutTrailingSymbols(line) : line)
            } else if continuesSentence(line, previous: kept.last, next: index + 1 < lines.count ? lines[index + 1] : nil) {
                kept.append(line)
            }
        }
        while kept.first?.trimmed.isEmpty == true { kept.removeFirst() }
        while kept.last?.trimmed.isEmpty == true { kept.removeLast() }
        return kept.joined(separator: "\n")
    }

    /// True when `text` holds nothing a subtitle would say: no text, one stray letter or symbol, or only junk lines.
    public static func isNoise(_ text: String) -> Bool {
        text.components(separatedBy: "\n").allSatisfy { $0.trimmed.isEmpty || isJunkLine($0) }
    }

    /// True for a detection that no viewer saw as a subtitle: noise text, a blip shorter than `minimumDurationMs`,
    /// or one or two letters that Vision read in a single frame without being sure.
    public static func isPhantom(_ cue: ClusteredCue) -> Bool {
        if isNoise(cue.representativeText) { return true }
        if cue.hasExactTimes, cue.endMs - cue.startMs < minimumDurationMs { return true }
        return isDoubtful(cue.representativeText) && cue.sampleTimestampsMs.count < 2
            && (cue.confidence < 0.6 || !cue.hasExactTimes)
    }

    /// True for text that grain and line art produce: noise, or one or two Latin letters or digits. Stage 2 may
    /// overrule it when it sees no subtitle.
    public static func isDoubtful(_ text: String) -> Bool {
        isNoise(text) || (letterCount(text) <= 2 && !text.unicodeScalars.contains(where: isCJK))
    }

    // MARK: - Vision readings

    /// Keeps the lines of one Vision reading that look like subtitles. Stray marks are smaller or larger than the
    /// main line, or Vision is unsure of them.
    public static func subtitleLines(in lines: [RecognizedSubtitleLine]) -> [RecognizedSubtitleLine] {
        let readable = lines.filter { !$0.text.trimmed.isEmpty }
        guard let main = readable.filter({ !isJunkLine($0.text) })
            .max(by: { (weight($0), -$0.box.y) < (weight($1), -$1.box.y) }) else { return [] }
        return readable.enumerated().filter { index, line in
            if line == main { return letterCount(line.text) > 2 || (line.confidence >= 0.5 && line.box.height >= 0.1) }
            guard !isJunkLine(line.text)
                || continuesSentence(
                    line.text, previous: index > 0 ? readable[index - 1].text : nil,
                    next: index + 1 < readable.count ? readable[index + 1].text : nil
                ) else { return false }
            if line.confidence < 0.4 && main.confidence >= 0.5 { return false }
            let ratio = line.box.height / max(main.box.height, 0.001)
            // Japanese credits stand beside or between English subtitles, while a Japanese lyric is centered on them.
            if isJapaneseOnly(line.text), !isJapaneseOnly(main.text) {
                let offset = (line.box.x + line.box.width / 2) - (main.box.x + main.box.width / 2)
                return abs(offset) <= 0.08 && (0.6...1.7).contains(ratio)
            }
            return letterCount(line.text) > 3 || (0.5...2).contains(ratio)
        }.map(\.element)
    }

    private static func weight(_ line: RecognizedSubtitleLine) -> Double {
        Double(letterCount(line.text)) * max(0.1, line.confidence)
    }

    // MARK: - One line

    /// True for a line that only OCR would produce, such as `"x=WJ"`, `"- *"`, `"~|"`, `"."` or a lone `"l"`.
    public static func isJunkLine(_ line: String) -> Bool {
        let text = line.trimmed
        guard !text.isEmpty, !text.contains("{\\"), !emoticons.contains(text) else { return false }
        let scalars = Array(text.unicodeScalars).filter { !CharacterSet.whitespaces.contains($0) }
        // Japanese, Chinese and Korean lines and lyrics are never judged.
        if scalars.contains(where: { isCJK($0) || musicNotes.contains($0) }) { return false }

        let digits = scalars.count { CharacterSet.decimalDigits.contains($0) }
        let letters = scalars.filter { CharacterSet.letters.contains($0) }
        if letters.isEmpty && digits == 0 { return !isExpressivePunctuation(scalars) }

        let words = text.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
        if words.contains(where: isWord) { return false }

        let hasSymbol = scalars.contains { strayMarks.contains($0) }
        if digits > 0 {
            // "03", "24/7", "50%" and "x = 3" stay. "x=W3" and "~1|" are noise.
            return hasSymbol && !isNumeric(text)
        }
        if hasSymbol { return true }
        if letters.count == 1 {
            // "I...", "W-!", "A?" and the grade "A+" are speech. "I", "l." and "o," are not.
            return !text.dropFirst().contains { "…!?+".contains($0) } && !text.hasSuffix("..") && !text.hasSuffix("-")
                && !text.hasSuffix("—") && !text.hasSuffix("–")
        }
        guard words.count == 1, let word = words.first, word.count <= 4 else { return false }
        return isConsonantSoup(word)
    }

    /// A word a person could say. Two letters need a vowel, and longer runs a vowel or a place in `spokenConsonants`.
    private static func isWord(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter)
        guard letters.count >= 2 else { return false }
        // Accented and non-Latin words are not judged by English rules.
        if letters.unicodeScalars.contains(where: { $0.value > 0x24F }) { return true }
        if sticks.contains(letters) { return false }
        if spokenConsonants.contains(letters.lowercased()) { return true }
        guard letters.count >= 3 || letters.first?.isUppercase == true || letters == letters.lowercased() else { return false }
        return letters.lowercased().folding(options: .diacriticInsensitive, locale: nil).contains { "aeiouy".contains($0) }
    }

    /// Letters without a vowel in an order no word or acronym has: `"xWJ"`, `"rn"`, `"lI"`.
    private static func isConsonantSoup(_ word: String) -> Bool {
        if sticks.contains(word) { return true }
        // "TV", "DJ" and other acronyms stay.
        return word != word.uppercased()
    }

    private static func isExpressivePunctuation(_ scalars: [Unicode.Scalar]) -> Bool {
        let text = String(String.UnicodeScalarView(scalars))
        guard text.allSatisfy({ ".…!?！？‼⁇⁈⁉。・-–—~〜\"“”'".contains($0) }) else { return false }
        return text.contains("…") || text.contains("...") || text.count { "!?！？‼⁇⁈⁉".contains($0) } >= 2
            || text.contains { "‼⁇⁈⁉".contains($0) }
    }

    private static func isNumeric(_ text: String) -> Bool {
        if text.allSatisfy({ $0.isNumber || " .,:;%$£€¥°+-–−/#()'\"!?".contains($0) }) { return true }
        // An equation has single letters and ends in a number.
        guard let equals = text.lastIndex(of: "=") else { return false }
        let right = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        return Double(right.replacingOccurrences(of: ",", with: "")) != nil
            && !text[..<equals].split { !$0.isLetter }.contains { $0.count > 1 }
    }

    /// `"I"` or `"a"` left alone by a line break belongs to the sentence around it.
    private static func continuesSentence(_ line: String, previous: String?, next: String?) -> Bool {
        guard ["I", "a", "A", "O"].contains(line.trimmed) else { return false }
        if let last = previous?.trimmed.last { return !".!?…\"”".contains(last) }
        return next?.trimmed.first?.isLowercase == true
    }

    /// Drops a lone symbol after a finished line (`"Hello there. *"`). A symbol on both ends marks lyrics.
    private static func withoutTrailingSymbols(_ line: String) -> String {
        var words = line.split(separator: " ", omittingEmptySubsequences: false)
        func isStray(_ word: Substring) -> Bool {
            !word.isEmpty && word.unicodeScalars.allSatisfy { strayMarks.contains($0) && $0 != "~" }
        }
        guard words.count > 1, let first = words.first(where: { !$0.isEmpty }), !isStray(first) else { return line }
        while words.count > 1, let last = words.last, last.isEmpty || isStray(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// Drops one letter that grain added before or after a finished line: `"Hey. i"`, `"l Hey."`. It could also start
    /// the next sentence, so use this only to compare readings of one line.
    public static func withoutStrayLetter(_ text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 1, let first = words.first, let last = words.last else { return text }
        func isLetter(_ word: Substring) -> Bool { word.count == 1 && word.first?.isASCII == true && word.first?.isLetter == true }
        if isLetter(last), let end = words[words.count - 2].last, ".!?…".contains(end) { return String(text[..<last.startIndex]) }
        if isLetter(first), !["A", "I", "O"].contains(first), words[1].first?.isUppercase == true {
            return String(text[first.endIndex...])
        }
        return text
    }

    /// Words that look misread: no vowel (`"ls"`), or a digit or a capital inside a word (`"r00m"`, `"StDfE"`).
    /// Names such as "McCoy" count too, so use it only to compare readings of one line.
    public static func misreadWordCount(_ text: String) -> Int {
        text.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.count { part in
            let word = String(part)
            if word.contains(/[a-z][0-9]+[a-z]/) || word.contains(/[a-z][A-Z]/) { return true }
            let letters = word.count(where: \.isLetter)
            guard letters == word.count, word != word.uppercased() else { return false }
            return letters == 1 ? !["a", "o"].contains(word) : !isWord(word)
        }
    }

    public static func letterCount(_ text: String) -> Int {
        text.unicodeScalars.count { CharacterSet.alphanumerics.contains($0) }
    }

    /// True for Japanese, Chinese or Korean text without a Latin word.
    private static func isJapaneseOnly(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isCJK) && !text.contains { $0.isASCII && $0.isLetter }
    }

    public static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3005...0x3007, 0x3041...0x30FA, 0x30FC...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF,
             0xF900...0xFAFF, 0xFF66...0xFF9D, 0x20000...0x3FFFF: true
        default: false
        }
    }

    // MARK: - Tables

    private static let musicNotes = CharacterSet(charactersIn: "♪♫♬♩")
    private static let strayMarks = CharacterSet(charactersIn: "=*~|^_<>{}[]\\§¤¦¬†‡¶•·°®©¢¥£€±×÷`")
    /// Vertical strokes that OCR reads as letters.
    private static let sticks: Set<String> = ["Il", "lI", "ll", "lil", "IlI", "lIl", "llI", "lll", "Ili", "li", "il"]
    private static let emoticons: Set<String> = [
        ":)", ":(", ":D", ":P", ";)", "XD", "xD", "^^", "^_^", "^.^", "T_T", "T.T", ">_<", "<3", "o_O", "O_o", "-_-",
        "=)", "=D", "\\o/", "m(_ _)m",
    ]
    private static let spokenConsonants: Set<String> = [
        "hm", "hmm", "hmmm", "hmph", "mm", "mmm", "mmhm", "nn", "nnn", "ngh", "sh", "shh", "shhh", "psst", "pst", "pfft",
        "pft", "tsk", "tch", "brr", "brrr", "grr", "grrr", "zzz", "zz", "phew", "mr", "mrs", "ms", "dr", "st", "jr",
        "sr", "lt", "sgt", "vs", "tv", "pc", "km", "kg", "cm", "hz", "khz", "mhz", "ghz", "db", "kw", "kph", "mph",
        "pm", "ph", "phd", "nth", "bgm", "cd", "dvd", "ltd", "mc", "dj", "ng",
    ]
}

private extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
