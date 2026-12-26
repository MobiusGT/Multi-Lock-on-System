import Foundation

// MARK: - 19i Lyrics of music players

/// Reads and writes `.lrc` lyrics: `[00:12.34]One line` and the enhanced kind with a time for every word or syllable,
/// `[00:12.34]<00:12.34>One <00:12.80>line<00:13.20>`.
public enum KaraokeLRCInterchange {
    public enum Format: String, CaseIterable, Sendable {
        /// Only the lines have times. Every player reads it.
        case standard
        /// Words and syllables too.
        case enhanced
    }

    public struct Line: Equatable, Sendable {
        public var startMs: Int
        public var endMs: Int
        public var text: String
        /// Nil when the file has no times for the words.
        public var karaoke: CueKaraoke?

        public init(startMs: Int, endMs: Int, text: String, karaoke: CueKaraoke? = nil) { (self.startMs, self.endMs, self.text, self.karaoke) = (startMs, endMs, text, karaoke) }
    }

    public struct Lyrics: Equatable, Sendable {
        /// `ti`, `ar`, `al`, `by`, `length` and so on, in small letters.
        public var tags: [String: String]
        public var lines: [Line]

        public init(tags: [String: String] = [:], lines: [Line]) { (self.tags, self.lines) = (tags, lines) }
        /// How many lines have times for their words.
        public var timedCount: Int { lines.count { $0.karaoke != nil } }
    }

    /// A line goes with the next one, but a pause of the song is not a line that somebody still reads.
    private static let longestMs = 10_000
    /// What the last word gets when nothing says where it ends.
    private static let lastWordMs = 1_000

    // MARK: Import

    private struct Word {
        var ms: Int
        var text: String
    }

    /// - Parameters:
    ///   - style: The look of the lines, which a lyrics file knows nothing about.
    ///   - timesPlainLines: Whether a line without times for its words gets evenly spaced syllables.
    ///   - durationMs: Of the video. Nothing goes on after its end. Zero when nobody knows.
    public static func parse(
        _ text: String, tagStyle: KaraokeTagStyle = .kf, style: KaraokeStyle = KaraokeStyle(), timesPlainLines: Bool = true, durationMs: Int = 0
    ) -> Lyrics {
        var tags: [String: String] = [:], found: [(ms: Int, order: Int, words: [Word], text: String)] = []
        for (order, raw) in text.trimmingPrefix("\u{FEFF}").components(separatedBy: .newlines).enumerated() {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces)), starts: [Int] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let inside = rest[rest.index(after: rest.startIndex)..<end]
                if let ms = time(inside) {
                    starts.append(ms)
                } else if starts.isEmpty, let colon = inside.firstIndex(of: ":"), inside[..<colon].allSatisfy({ $0.isLetter || $0 == "#" }) {
                    tags[inside[..<colon].lowercased()] = inside[inside.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                } else {
                    // `[Chorus]` is a part of the lyrics.
                    break
                }
                rest = rest[rest.index(after: end)...]
            }
            guard let first = starts.first else { continue }
            let (words, plain) = words(rest, startMs: first)
            for start in starts { found.append((start, order, words.map { Word(ms: $0.ms - first + start, text: $0.text) }, plain)) }
        }
        // `[offset:+500]` shows all lines half a second earlier.
        let offset = tags.removeValue(forKey: "offset").flatMap { Int($0.trimmingPrefix("+")) }.map(SubtitleTime.clamp) ?? 0, length = tags["length"].flatMap { time(Substring($0)) } ?? 0
        let end = [durationMs, length].filter { $0 > 0 }.min() ?? .max
        found.sort { ($0.ms, $0.order) < ($1.ms, $1.order) }
        var lines: [Line] = []
        for (place, line) in found.enumerated() where !line.text.isEmpty {
            let next = found[place...].first { $0.ms > line.ms }?.ms ?? .max
            // A time without a word after it is where the last one ends.
            let isClosed = line.words.last?.text.isEmpty == true, last = line.words.last?.ms ?? line.ms
            var stop = isClosed ? last : min(next, line.words.isEmpty ? line.ms + longestMs : last + max(lastWordMs, min(longestMs, next == .max ? lastWordMs : next - last)))
            // An empty line after it ends it too, and it can stay a little longer than its last word.
            if isClosed, let blank = found[place...].first(where: { $0.ms > line.ms }), blank.text.isEmpty, blank.ms > stop { stop = blank.ms }
            // 20b: a time or an offset of a broken file stays within what a script can hold.
            func moved(_ ms: Int) -> Int { min(SubtitleTime.limit, max(0, ms - offset)) }
            let start = min(SubtitleTime.limit - 10, moved(line.ms)), shownEnd = min(max(start + 10, moved(stop)), max(end, start + 10))
            var shown = Line(startMs: start, endMs: shownEnd, text: line.text)
            if !line.words.isEmpty {
                shown.karaoke = karaoke(line.words.map { Word(ms: max(start, moved($0.ms)), text: $0.text) }, start: start, end: isClosed ? max(start, moved(last)) : shownEnd, tagStyle, style)
            } else if timesPlainLines {
                shown.karaoke = CueKaraoke(evenly: line.text, durationMs: shownEnd - start, tagStyle: tagStyle, style: style)
            }
            if let karaoke = shown.karaoke { shown.text = karaoke.text }
            lines.append(shown)
        }
        return Lyrics(tags: tags, lines: lines)
    }

    /// Every hundredth of a second counts from the start of the line, so nothing is rounded twice.
    private static func karaoke(_ words: [Word], start: Int, end: Int, _ tagStyle: KaraokeTagStyle, _ style: KaraokeStyle) -> CueKaraoke? {
        func cs(_ ms: Int) -> Int { (max(start, ms) - start + 5) / 10 }
        let sung = words.last?.text.isEmpty == true ? Array(words.dropLast()) : words
        guard let first = sung.first else { return nil }
        var last = cs(first.ms), syllables: [CueKaraoke.Syllable] = []
        for (place, word) in sung.enumerated() {
            let next = max(last, place + 1 < sung.count ? cs(sung[place + 1].ms) : cs(end))
            syllables.append(.init(text: word.text, durationCs: next - last))
            last = next
        }
        return CueKaraoke(leadCs: cs(first.ms), syllables: syllables, tagStyle: tagStyle, style: style)
    }

    /// The words of a line with their times. Without any, there is only its text.
    private static func words(_ text: Substring, startMs: Int) -> (words: [Word], text: String) {
        var words: [Word] = [], place = text.startIndex, begin = text.startIndex, ms: Int?
        func close(_ end: Substring.Index) {
            let part = String(text[begin..<end])
            // Letters before the first time belong to the start of the line.
            if let ms { words.append(Word(ms: ms, text: part)) } else if !part.trimmingCharacters(in: .whitespaces).isEmpty { words.append(Word(ms: startMs, text: part)) }
        }
        while let open = text[place...].firstIndex(of: "<") {
            guard let end = text[open...].firstIndex(of: ">"), let time = time(text[text.index(after: open)..<end]) else {
                // `<3` is a heart.
                place = text.index(after: open)
                continue
            }
            close(open)
            (ms, begin, place) = (time, text.index(after: end), text.index(after: end))
        }
        guard ms != nil else { return ([], tidy(String(text))) }
        close(text.endIndex)
        // Some files have a space on both sides of a time, and none belongs to the start or the end of the line.
        var endsWithSpace = true
        for index in words.indices {
            if endsWithSpace { words[index].text = String(words[index].text.drop(while: \.isWhitespace)) }
            if !words[index].text.isEmpty { endsWithSpace = words[index].text.last?.isWhitespace == true }
        }
        while let last = words.lastIndex(where: { !$0.text.isEmpty }), words[last].text.last?.isWhitespace == true { words[last].text.removeLast() }
        return (words, words.map(\.text).joined())
    }

    private static func tidy(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// `01:23.45`, `1:23.456`, `01:23:45` and `01:23`, in milliseconds.
    private static func time(_ text: Substring) -> Int? {
        guard let match = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(\d{1,3}):(\d{1,2})(?:[.:,](\d{1,3}))?/), let minutes = Int(match.output.1), let seconds = Int(match.output.2), seconds < 60
        else { return nil }
        let part = match.output.3.flatMap { Int(($0 + "000").prefix(3)) } ?? 0
        return (minutes * 60 + seconds) * 1_000 + part
    }

    // MARK: Export

    /// - Parameter title: For `[ti:…]`. Nothing is written for an empty one.
    public static func export(_ lines: [Line], format: Format, title: String = "") -> String {
        var output: [String] = []
        let title = tidy(title)
        if !title.isEmpty { output.append("[ti:\(title)]") }
        output.append("[re:Multi Lock-on System]")
        let lines = lines.enumerated().filter { !tidy($0.element.text).isEmpty }.sorted { ($0.element.startMs, $0.offset) < ($1.element.startMs, $1.offset) }.map(\.element)
        for (place, line) in lines.enumerated() {
            var end = line.startMs
            if format == .enhanced, let karaoke = line.karaoke, !karaoke.syllables.isEmpty {
                let times = karaoke.boundaries.map { SubtitleTime.clamp(line.startMs) + $0 * 10 }
                let words = zip(karaoke.syllables, times).map { "<\(stamp($1))>" + $0.text.map { $0.isNewline ? " " : String($0) }.joined() }
                output.append("[\(stamp(line.startMs))]\(words.joined())<\(stamp(times[times.count - 1]))>")
                end = times[times.count - 1]
            } else {
                output.append("[\(stamp(line.startMs))]\(tidy(line.text))")
            }
            // A time without words clears the line, unless the next one takes its place anyway.
            let next = lines[(place + 1)...].first { $0.startMs > line.startMs }?.startMs ?? .max, isLast = place == lines.count - 1 || lines[place + 1].startMs > line.startMs
            if isLast, cs(line.endMs) < cs(next), cs(line.endMs) != cs(end) { output.append("[\(stamp(line.endMs))]") }
        }
        return output.joined(separator: "\n") + "\n"
    }

    private static func cs(_ ms: Int) -> Int { ms >= .max - 5 ? .max : (max(0, ms) + 5) / 10 }

    /// `01:23.45`
    private static func stamp(_ ms: Int) -> String {
        let cs = cs(ms)
        return String(format: "%02d:%02d.%02d", cs / 6_000, cs / 100 % 60, cs % 100)
    }
}
