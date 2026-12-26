import Foundation

// MARK: - 19z A short script that asks for every font once

/// A script with one line for each pair of a style and a font that the export uses. The line holds every letter that the
/// export shows in that pair, so a strict font check needs one sample for a pair and still finds each missing glyph.
/// Each line has a style of its own, because libass also asks for the font of a style whose text is all in another one.
public struct PreExportFontProbe: Sendable {
    public struct Sample: Equatable, Sendable {
        public var style: String
        public var font: String
        /// When the probe shows the pair.
        public var probeMs: Int
        /// When the export shows it for the first time.
        public var firstShownMs: Int
    }

    public private(set) var script = ""
    public private(set) var samples: [Sample] = []

    private static let sampleLengthMs = 1_000
    /// A line break after this many letters keeps the picture of a pair small.
    private static let lettersPerRow = 64

    private struct Pair: Hashable {
        var style: String
        var font: String
    }

    private struct Use {
        var style: String
        var font: String
        var firstShownMs: Int
        var letters: [Character] = []
        var known: Set<Character> = []
    }

    /// Nil when the task ends before the script was read.
    public init?(ass: String) {
        let parsed = KaraokeScript(ass)
        let fonts = Dictionary(parsed.styles.map { ($0.name.lowercased(), (name: $0.name, font: $0.fields[1])) }) { _, last in last }
        guard let fallback = fonts["default"] ?? parsed.styles.first.map({ ($0.name, $0.fields[1]) }) else { return }

        var uses: [Pair: Use] = [:], order: [Pair] = [], seen: Set<[String]> = []
        for case .event(let event, _) in parsed.lines where !event.isComment && !event.text.isEmpty {
            if Task.isCancelled { return nil }
            guard seen.insert([event.style, event.text]).inserted else { continue }
            let base = fonts[event.style.trimmingCharacters(in: CharacterSet(charactersIn: "* ")).lowercased()] ?? fallback
            Self.read(event.text, base: base, styles: fonts) { style, font, text in
                let pair = Pair(style: style.lowercased(), font: font.lowercased())
                if uses[pair] == nil {
                    uses[pair] = Use(style: style, font: font, firstShownMs: (event.startMs + event.endMs) / 2)
                    order.append(pair)
                }
                for letter in text where uses[pair]?.known.insert(letter).inserted == true { uses[pair]?.letters.append(letter) }
            }
        }

        var lines = ["[Script Info]", "ScriptType: v4.00+"] + parsed.info.filter { $0.lowercased().hasPrefix("playres") }
        let used = order.compactMap { uses[$0] }
        lines += ["", "[V4+ Styles]", ASSExporter.styleFormatLine] + used.enumerated().compactMap { index, use in
            parsed.styles.last { $0.name == use.style }.map {
                var style = $0
                (style.name, style.fields[1]) = ("Probe \(index)", use.font)
                return style.line
            }
        } + ["", "[Events]", ASSExporter.eventFormatLine]
        for (index, use) in used.enumerated() {
            let start = index * Self.sampleLengthMs
            let rows = stride(from: 0, to: use.letters.count, by: Self.lettersPerRow).map {
                String(use.letters[$0..<min($0 + Self.lettersPerRow, use.letters.count)])
            }
            lines.append(
                "Dialogue: 0,\(ASSExporter.formatTimestamp(start)),\(ASSExporter.formatTimestamp(start + Self.sampleLengthMs)),"
                    + "Probe \(index),,0,0,0,,\(rows.joined(separator: "\\N"))"
            )
            samples.append(Sample(style: use.style, font: use.font, probeMs: start + Self.sampleLengthMs / 2, firstShownMs: use.firstShownMs))
        }
        script = lines.joined(separator: "\n") + "\n"
    }

    /// The moment of the export that a sample of the probe stands for.
    public func shownMs(atProbeMs ms: Int) -> Int {
        let index = ms / Self.sampleLengthMs
        return samples.indices.contains(index) ? samples[index].firstShownMs : ms
    }

    /// Hands out the text of an event in pieces that one font draws. Drawings and spaces need no font.
    private static func read(
        _ text: String, base: (name: String, font: String), styles: [String: (name: String, font: String)],
        piece: (_ style: String, _ font: String, _ text: String) -> Void
    ) {
        var current = base, isDrawing = false, rest = Substring(text)
        while !rest.isEmpty {
            let open = rest.firstIndex(of: "{") ?? rest.endIndex
            if !isDrawing {
                let shown = rest[..<open].replacingOccurrences(of: "\\N", with: "").replacingOccurrences(of: "\\n", with: "")
                    .replacingOccurrences(of: "\\h", with: "").filter { !$0.isWhitespace && $0 != "\\" && $0 != "}" }
                if !shown.isEmpty { piece(current.name, current.font, shown) }
            }
            guard open < rest.endIndex, let close = rest[open...].firstIndex(of: "}") else { return }
            for tag in rest[rest.index(after: open)..<close].split(separator: "\\").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if tag.hasPrefix("fn") {
                    let name = tag.dropFirst(2).trimmingCharacters(in: .whitespaces)
                    // `\fn` and `\fn0` go back to the font of the style.
                    current.font = name.isEmpty || name == "0" ? (styles[current.name.lowercased()] ?? base).font : name
                } else if tag.hasPrefix("r") {
                    current = styles[tag.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()] ?? base
                } else if tag.first == "p", let scale = Int(tag.dropFirst()) {
                    isDrawing = scale > 0
                }
            }
            rest = rest[rest.index(after: close)...]
        }
    }
}
