import Foundation

/// Which English track repeats what a hardsub or bitmap source shows on screen.
public struct HonorificsSourceMatch: Equatable, Sendable {
    public enum Track: String, Equatable, Sendable {
        case eng, enm
    }

    /// `enm` when the source writes honorifics, `eng` when it writes none.
    public let track: Track
    /// Honorifics found across every line.
    public let honorificCount: Int
    /// Lines with readable text.
    public let lineCount: Int
    /// The first few different ones, as the source writes them, such as `Tanaka-san`.
    public let examples: [String]
}

/// Reads the text OCR found in a hardsub or bitmap source and tells whether its translator kept honorifics.
/// It never looks at edited text, so the answer stays about the source.
public struct HonorificsSourceMatchEngine: Sendable {
    /// Text subtitles have no picture to be faithful to, so they get no match.
    public enum Source: Equatable, Sendable {
        case hardsub, bitmap, text

        public init(kind: InputSourceKind, path: String) {
            let textFormats: Set<String> = ["srt", "ass", "ssa", "vtt", "webvtt", "ttml", "txt"]
            if textFormats.contains((path as NSString).pathExtension.lowercased()) {
                self = .text
            } else {
                self = kind == .burnedInVideo ? .hardsub : .bitmap
            }
        }
    }

    private static let maxExamples = 3

    private let suffixes: Set<String>

    /// `customSuffixes` are the show's own honorific rules, without the hyphen.
    public init(customSuffixes: [String] = []) {
        suffixes = Self.standard.union(customSuffixes.map { $0.lowercased() })
    }

    public func match(lines: [String], source: Source) -> HonorificsSourceMatch? {
        guard source != .text else { return nil }
        var readable = 0, count = 0
        var examples: [String] = []
        for line in lines where line.contains(where: \.isLetter) {
            readable += 1
            for honorific in honorifics(in: line) {
                count += 1
                if examples.count < Self.maxExamples, !examples.contains(honorific) { examples.append(honorific) }
            }
        }
        guard readable > 0 else { return nil }
        return HonorificsSourceMatch(
            track: count > 0 ? .enm : .eng, honorificCount: count, lineCount: readable, examples: examples
        )
    }

    /// An honorific is a suffix hyphenated to a name. Without the hyphen, words such as "sandwich", "channel"
    /// and "sense" would count, and a lone "Sensei" reads the same in both tracks.
    func honorifics(in text: String) -> [String] {
        let word = /(?<name>[\p{L}][\p{L}\p{M}'’]*)[-\u{2010}\u{2011}\u{2013}](?<suffix>\p{L}+)/
        return text.matches(of: word).compactMap { match in
            let name = String(match.name), suffix = String(match.suffix), stem = name.lowercased()
            guard suffixes.contains(suffix.lowercased()), !Self.nonNames.contains(stem) else { return nil }
            // A stutter, as in "S-Sensei!", repeats the word's first letter and names nobody.
            if name.count == 1, suffix.lowercased().hasPrefix(stem) { return nil }
            let rest = text[match.range.upperBound...]
            // "Wait-San Francisco" and "Tokyo–San Diego" are places.
            if suffix == "San", rest.wholeMatch(of: /\s+\p{Lu}\p{Ll}.*/.dotMatchesNewlines()) != nil { return nil }
            return "\(name)-\(suffix)"
        }
    }

    /// Family and rank words count only when they follow a name, as in "Rin-nee".
    private static let standard: Set<String> = [
        "san", "kun", "chan", "sama", "sensei", "senpai", "sempai", "dono", "tan", "kouhai", "kohai", "chin", "tono",
        "nii", "nee", "niisan", "neesan", "niichan", "neechan", "niisama", "neesama", "aniki", "aneki", "hime",
        "ojisan", "obasan", "jiisan", "baasan", "taichou", "taicho", "buchou", "bucho", "shishou", "shisho", "sensee",
    ]

    /// First halves of English compounds, such as "sun-tan" and "ex-sensei".
    private static let nonNames: Set<String> = [
        "sun", "spray", "fake", "and", "ex", "non", "anti", "self", "pre", "pro", "co", "re", "un", "sub", "semi", "multi",
        "mid", "half", "all", "no", "so", "a", "the", "my", "your", "our", "his", "her", "their", "this", "that", "old", "new",
        "one", "two", "three", "double",
    ]
}
