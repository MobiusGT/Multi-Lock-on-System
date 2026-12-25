import Foundation

// MARK: - 19d-3a Lines of an `.ass` script

/// One `Dialogue:` or `Comment:` line with all of its fields as the file has them. It is stored as that line.
public struct KaraokeScriptEvent: Hashable, Sendable {
    public var isComment: Bool
    public var layer: Int
    public var startMs: Int
    public var endMs: Int
    public var style: String
    public var actor: String
    /// Text, because `0` and `0000` are the same margin in two files.
    public var marginL: String
    public var marginR: String
    public var marginV: String
    public var effect: String
    public var text: String

    static let columns = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]

    public init(
        isComment: Bool = false, layer: Int = 0, startMs: Int, endMs: Int, style: String, actor: String = "", marginL: String = "0", marginR: String = "0",
        marginV: String = "0", effect: String = "", text: String
    ) {
        (self.isComment, self.layer, self.startMs, self.endMs) = (isComment, layer, startMs, endMs)
        (self.style, self.actor, self.marginL, self.marginR, self.marginV) = (style, actor, marginL, marginR, marginV)
        (self.effect, self.text) = (effect, text)
    }

    /// Nil for a line that is no event. `columns` is the `Format:` line of the file.
    init?(line: some StringProtocol, columns: [String] = Self.columns) {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let kind = line[..<colon].lowercased()
        guard kind == "dialogue" || kind == "comment", !columns.isEmpty else { return nil }
        let fields = line[line.index(after: colon)...].drop { $0 == " " }.split(separator: ",", maxSplits: columns.count - 1, omittingEmptySubsequences: false)
        guard fields.count == columns.count else { return nil }
        func field(_ name: String) -> String? { columns.firstIndex(of: name).map { String(fields[$0]) } }
        func name(_ column: String) -> String { field(column)?.trimmingCharacters(in: .whitespaces) ?? "" }
        guard let start = field("start").flatMap({ SubtitleTime.parse($0) }), let end = field("end").flatMap({ SubtitleTime.parse($0) }), let text = field("text")
        else { return nil }
        self.init(
            isComment: kind == "comment", layer: Int(name("layer")) ?? 0, startMs: start, endMs: end, style: name("style"), actor: name("name"),
            marginL: name("marginl"), marginR: name("marginr"), marginV: name("marginv"), effect: name("effect"), text: text
        )
    }

    public var line: String { line(offsetMs: 0, style: style) }

    func line(offsetMs: Int, style: String) -> String {
        let start = ASSExporter.formatTimestamp(startMs + offsetMs), end = ASSExporter.formatTimestamp(endMs + offsetMs)
        return "\(isComment ? "Comment" : "Dialogue"): \(layer),\(start),\(end),\(style),\(actor),\(marginL),\(marginR),\(marginV),\(effect),\(text)"
    }
}

extension KaraokeScriptEvent: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let event = Self(line: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "This is no line of an .ass script.")
        }
        self = event
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(line)
    }
}

// MARK: Kinds of lines

extension KaraokeScriptEvent {
    /// The words of the `Effect` field, in small letters.
    private var effectWords: [String] { effect.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }

    /// A `code` or `template` line of the Karaoke Templater.
    var isTemplate: Bool { isComment && ["code", "template"].contains(effectWords.first) }
    var isCode: Bool { isComment && effectWords.first == "code" }

    /// Code that runs before the first line. That is what a `code` line does without another class.
    var isCodeOnce: Bool { isCode && !effectWords.contains { ["line", "syl", "furi"].contains($0) } }
    /// A template or code for the lines of every style.
    var isForAllStyles: Bool { isTemplate && effectWords.contains("all") }

    /// A line that a template was applied to.
    var isKaraokeSource: Bool { isComment && effect.lowercased().contains("karaoke") }

    /// A line that a template made: `fx` in Aegisub, `Effector [Fx]` or `fx, …` in other tools.
    var isGenerated: Bool {
        guard !isComment else { return false }
        let effect = effect.lowercased().trimmingCharacters(in: .whitespaces)
        return effect == "fx" || effect.contains("[fx]") || effect.hasPrefix("fx,") || effect.hasPrefix("fx ")
    }
}

// MARK: - Styles

/// The fields of a `Style:` line as a template gets them.
struct KaraokeScriptStyle: Equatable {
    static let furiganaSuffix = "-furigana"

    var name: String
    /// All 23 columns of `[V4+ Styles]`.
    var fields: [String]

    /// Nil for a line that is no style. Columns that the file leaves out get their usual values.
    init?(line: some StringProtocol, columns: [String] = []) {
        guard line.lowercased().hasPrefix("style:") else { return nil }
        let raw = line.dropFirst(6).split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let normalized = ASSStyleMerger.normalizedStyle(raw, format: columns)
        fields = normalized.dropFirst("Style: ".count).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 23, !fields[0].isEmpty else { return nil }
        name = fields[0]
    }

    var line: String { "Style: " + ([name] + fields.dropFirst()).joined(separator: ",") }

    private func number(_ column: Int, _ usual: Double) -> Double { Double(fields[column]).flatMap { $0.isFinite ? $0 : nil } ?? usual }
    /// `-1`, and also a weight such as 700.
    private func flag(_ column: Int) -> Bool { number(column, 0) != 0 }

    var text: ScriptTextMeasurer.Style {
        .init(
            fontName: fields[1], fontSize: number(2, 48), bold: flag(7), italic: flag(8), scaleX: number(11, 100), scaleY: number(12, 100),
            spacing: number(13, 0)
        )
    }

    var primaryHex: String { "#" + Self.hexDigits(fields[3]).suffix(6).reversedPairs }
    // 19i: for a line that is drawn in its look.
    var secondaryHex: String { "#" + Self.hexDigits(fields[4]).suffix(6).reversedPairs }
    var outlineHex: String { "#" + Self.hexDigits(fields[5]).suffix(6).reversedPairs }
    var outline: Double { max(0, number(16, 0)) }
    var shadow: Double { max(0, number(17, 0)) }
    /// As on a number pad.
    var alignment: Int { Int(min(9, max(1, number(18, 2).rounded(.towardZero)))) }
    var margins: (left: Double, right: Double, vertical: Double) { (max(0, number(19, 0)), max(0, number(20, 0)), max(0, number(21, 0))) }

    /// The style that karaskel makes for the furigana of this one.
    var furigana: Self {
        var copy = self
        copy.name += Self.furiganaSuffix
        for column in [2, 16, 17] { copy.fields[column] = ASSNumber.format(number(column, 0) / 2) }
        return copy
    }

    /// In the order that the templater reads: see `KaraokeLuaScripts`.
    var record: [String] {
        func color(_ column: Int) -> String { "&H\(Self.hexDigits(fields[column]))&" }
        func value(_ column: Int, _ usual: Double) -> String { String(number(column, usual)) }
        let flags = [7, 8, 9, 10].map { flag($0) ? "1" : "0" }
        let shape = [value(11, 100), value(12, 100), value(13, 0), value(14, 0), value(15, 1), value(16, 0), value(17, 0)]
        let alignment = min(9, max(1, number(18, 2).rounded(.towardZero)))
        return ["style", name, fields[1], value(2, 48)] + (3...6).map(color) + flags + shape
            + [String(alignment), value(19, 0), value(20, 0), value(21, 0), value(22, 1)]
    }

    /// `AABBGGRR` of any way to write a color, also of a plain number.
    private static func hexDigits(_ color: String) -> String {
        let digits = color.uppercased().filter { $0 != "&" }
        let value = digits.hasPrefix("H") ? UInt64(digits.dropFirst(), radix: 16) : Int64(digits).map { UInt64(bitPattern: $0) }
        return String(format: "%08X", UInt32(truncatingIfNeeded: value ?? 0xFF_FFFF))
    }
}

private extension StringProtocol {
    /// `BBGGRR` as `RRGGBB`.
    var reversedPairs: String {
        let letters = Array(self)
        return stride(from: letters.count - 2, through: 0, by: -2).map { String(letters[$0...$0 + 1]) }.joined()
    }
}

// MARK: - The script

/// An `.ass` file divided into what a karaoke block needs. Other lines keep their text and place.
struct KaraokeScript {
    static let eventLimit = 300_000

    enum Line {
        case event(KaraokeScriptEvent, raw: Substring)
        case other(Substring)
    }

    /// `Key: value` of `[Script Info]`, without notes.
    var info: [String] = []
    var styles: [KaraokeScriptStyle] = []
    var lines: [Line] = []

    init(_ ass: String) {
        let text = ass.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var section = "", styleColumns: [String] = [], eventColumns = KaraokeScriptEvent.columns, count = 0
        func columns(_ line: Substring) -> [String] {
            line[line.index(after: line.firstIndex(of: ":") ?? line.startIndex)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.drop { $0 == " " || $0 == "\t" || $0 == "\u{FEFF}" }
            if line.hasPrefix("[") {
                section = line.trimmingCharacters(in: .whitespaces).lowercased()
            } else if section == "[events]" {
                if line.lowercased().hasPrefix("format:") {
                    // The text is the last column, because it has commas of its own.
                    let named = columns(line)
                    if named.last == "text" { eventColumns = named }
                } else if count < Self.eventLimit, let event = KaraokeScriptEvent(line: line, columns: eventColumns) {
                    count += 1
                    lines.append(.event(event, raw: raw))
                    continue
                }
            } else if section.hasPrefix("[v4") {
                if line.lowercased().hasPrefix("format:") {
                    styleColumns = columns(line)
                } else if let style = KaraokeScriptStyle(line: line, columns: styleColumns) {
                    // libass and Aegisub take the last one of a name.
                    if let known = styles.firstIndex(where: { $0.name == style.name }) { styles[known] = style } else { styles.append(style) }
                }
            } else if section == "[script info]", !line.hasPrefix(";"), !line.hasPrefix("!"), line.contains(":") {
                info.append(line.trimmingCharacters(in: .whitespaces))
            }
            lines.append(.other(raw))
        }
    }
}

/// `PlayRes` and `LayoutRes` of a script.
struct KaraokeScriptResolution: Equatable {
    var playRes: (x: Int, y: Int)
    /// Zero for a script without one.
    var layoutRes: (x: Int, y: Int)

    /// Fills in what is missing as Aegisub and libass do.
    init(info: [String]) {
        func value(_ key: String) -> Int {
            info.lazy.compactMap { line -> Int? in
                guard let colon = line.firstIndex(of: ":"), line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == key else { return nil }
                return Int(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            }.first.map { min(max(0, $0), 100_000) } ?? 0
        }
        var (x, y) = (value("playresx"), value("playresy"))
        if x == 0, y == 0 {
            (x, y) = (384, 288)
        } else if x == 0 {
            x = y == 1_024 ? 1_280 : max(1, y * 4 / 3)
        } else if y == 0 {
            y = x == 1_280 ? 1_024 : max(1, x * 3 / 4)
        }
        playRes = (x, y)
        let layout = (value("layoutresx"), value("layoutresy"))
        layoutRes = layout.0 > 0 && layout.1 > 0 ? layout : (0, 0)
    }

    static func == (a: Self, b: Self) -> Bool { a.playRes == b.playRes && a.layoutRes == b.layoutRes }
}
