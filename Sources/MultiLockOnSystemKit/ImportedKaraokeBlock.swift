import Foundation

// MARK: - 19d-3a A song of a script

/// A lyric line of a song: the `Comment: … karaoke` row that its template is applied to.
public struct ImportedKaraokeLine: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// The line as it is in the script.
    public var event: KaraokeScriptEvent
    /// 19s: preserved original MOSS `[Sxx]` actor metadata so mapped Song Block lines can be re-mapped.
    public var rawActorTag: String?
    /// 20b: the line of Sub Review that it was made of. Nil for one that was imported, and for every song of before.
    public var sourceCueID: UUID?

    public init(id: UUID = UUID(), event: KaraokeScriptEvent, rawActorTag: String? = nil, sourceCueID: UUID? = nil) {
        (self.id, self.event, self.rawActorTag, self.sourceCueID) = (id, event, rawActorTag, sourceCueID)
    }

    /// A field that nobody touched is written as it was read, so only a changed line gets another text.
    public var karaoke: CueKaraoke {
        get { CueKaraoke(sourceText: event.text) }
        set { if newValue != karaoke { event.text = newValue.sourceText } }
    }

    /// The lyric without tags and furigana.
    public var text: String {
        get { karaoke.text }
        set { karaoke.setText(newValue) }
    }

    public var startMs: Int { event.startMs }
    public var endMs: Int { event.endMs }

    /// Other times for the line. A syllable stays at its moment of the song.
    public mutating func setTimes(startMs: Int, endMs: Int) {
        let start = min(max(0, startMs), SubtitleTime.limit), moved = start - event.startMs
        if moved != 0 {
            var karaoke = karaoke
            if moved < 0, karaoke.syllables.first?.text.isEmpty == true {
                karaoke.syllables[0].durationCs -= Int((Double(moved) / 10).rounded())
            } else {
                karaoke = karaoke.moved(startByMs: moved)
            }
            self.karaoke = karaoke
        }
        (event.startMs, event.endMs) = (start, min(max(start, endMs), SubtitleTime.limit))
    }
}

/// Rows of an effect that belong together: those of one layer that draw a shape, or those that show text.
public struct ImportedKaraokeLayer: Codable, Hashable, Comparable, Sendable {
    public var number: Int
    /// `\p` shapes such as sparkles, hearts and petals.
    public var isDrawing: Bool

    public init(number: Int, isDrawing: Bool) { (self.number, self.isDrawing) = (number, isDrawing) }

    public static func < (a: Self, b: Self) -> Bool { (a.number, a.isDrawing ? 1 : 0) < (b.number, b.isDrawing ? 1 : 0) }
}

public struct ImportedKaraokeLayerSummary: Identifiable, Equatable, Sendable {
    public var layer: ImportedKaraokeLayer
    public var rowCount: Int
    public var isMuted: Bool

    public var id: ImportedKaraokeLayer { layer }
}

/// A color of an effect.
public struct ImportedKaraokeSwatch: Identifiable, Hashable, Sendable {
    /// `#RRGGBB`
    public var hex: String
    /// How often the effect names it.
    public var count: Int

    public var id: String { hex }
}

/// One song of an `.ass` script with everything that its effect consists of. Only `lines` are there to be edited; the templates and
/// the rows that they made stay as they were until they are applied again.
public struct ImportedKaraokeBlock: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// `OP`, `ED 2`, `Insert Song`
    public var name: String
    public var section: SongSection
    /// `Key: value` of the script, for its size and what a template reads.
    public var scriptInfo: [String]
    /// Every `Style:` line, because a template can use any of them.
    public var styles: [String]
    /// `code` and `template` lines
    public var templates: [KaraokeScriptEvent] { didSet { if templates != oldValue { needsReapply = true } } }
    public var lines: [ImportedKaraokeLine] {
        didSet {
            guard lines != oldValue else { return }
            needsReapply = true
            keepSingers(oldValue)
        }
    }
    /// The `Dialogue: … fx` rows.
    public var effects: [KaraokeScriptEvent]
    /// Layers that stay in the song but not in an export.
    public var mutedLayers: Set<ImportedKaraokeLayer>
    /// Whether the lyrics or templates changed since the rows were made.
    public var needsReapply: Bool
    // 19i
    /// How every line of the song comes in and goes out. The app then draws the lyrics itself, in the styles of the script, and the
    /// rows of the template wait in `resting`. Nil for a song that its template draws.
    public var choreography: KaraokeLineChoreography? { didSet { if choreography != oldValue { needsReapply = true } } }
    /// Lines that do it in another way, such as a chorus. By the `id` of the line.
    public var lineChoreographyOverrides: [UUID: KaraokeLineChoreography] = [:] { didSet { if lineChoreographyOverrides != oldValue { needsReapply = true } } }
    /// What the template made, while the app draws the song.
    public internal(set) var resting: Resting?
    // 19j
    /// The vocalists of the song and who sings what. The app draws the lines that somebody has. Nil for a song without them.
    public var cast: KaraokeVocalistCast? { didSet { if cast != oldValue { needsReapply = true } } }
    /// How far the song was moved. `place(_:)` changes it, because the finished rows go along.
    public internal(set) var placement: KaraokeBlockPlacement?
    /// Styles that were made for the vocalists, by name.
    var castStyles: [String] = []
    /// 19k: the beats of the song, for the strips of its lines. It draws nothing on the video.
    public var beatGrid: KaraokeBeatGrid?

    public struct Resting: Codable, Equatable, Sendable {
        var effects: [KaraokeScriptEvent]
        var mutedLayers: Set<ImportedKaraokeLayer>
    }

    /// The choreography of one line, as it is saved.
    private struct LineOverride: Codable {
        var line: UUID
        var choreography: KaraokeLineChoreography
    }

    public init(
        id: UUID = UUID(), name: String, section: SongSection = .none, scriptInfo: [String], styles: [String], templates: [KaraokeScriptEvent] = [],
        lines: [ImportedKaraokeLine] = [], effects: [KaraokeScriptEvent] = [], mutedLayers: Set<ImportedKaraokeLayer> = [], needsReapply: Bool = false,
        choreography: KaraokeLineChoreography? = nil, lineChoreographyOverrides: [UUID: KaraokeLineChoreography] = [:], cast: KaraokeVocalistCast? = nil
    ) {
        (self.id, self.name, self.section, self.scriptInfo, self.styles) = (id, name, section, scriptInfo, styles)
        (self.templates, self.lines, self.effects) = (templates, lines, effects)
        (self.mutedLayers, self.needsReapply) = (mutedLayers, needsReapply)
        (self.choreography, self.lineChoreographyOverrides, self.cast) = (choreography, lineChoreographyOverrides, cast)
    }

    private enum CodingKeys: String, CodingKey { case id, name, section, scriptInfo, styles, templates, lines, effects, mutedLayers, needsReapply, choreography, lineChoreographyOverrides, resting, cast, placement, castStyles, beatGrid }

    /// A field that is missing or that a newer version writes in another way is empty, so the rest of the project still opens.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func list<Item: Decodable>(_ key: CodingKeys) -> [Item] { (try? c.decodeIfPresent([Item].self, forKey: key)) ?? [] }
        self.init(
            id: (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID(), name: (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "",
            section: (try? c.decodeIfPresent(SongSection.self, forKey: .section)) ?? .none, scriptInfo: list(.scriptInfo), styles: list(.styles),
            templates: list(.templates), lines: list(.lines), effects: list(.effects), mutedLayers: Set(list(.mutedLayers) as [ImportedKaraokeLayer]),
            needsReapply: (try? c.decodeIfPresent(Bool.self, forKey: .needsReapply)) ?? false,
            choreography: try? c.decodeIfPresent(KaraokeLineChoreography.self, forKey: .choreography),
            lineChoreographyOverrides: Dictionary((list(.lineChoreographyOverrides) as [LineOverride]).map { ($0.line, $0.choreography) }) { first, _ in first },
            cast: try? c.decodeIfPresent(KaraokeVocalistCast.self, forKey: .cast)
        )
        resting = try? c.decodeIfPresent(Resting.self, forKey: .resting)
        (placement, castStyles) = (try? c.decodeIfPresent(KaraokeBlockPlacement.self, forKey: .placement), list(.castStyles))
        beatGrid = try? c.decodeIfPresent(KaraokeBeatGrid.self, forKey: .beatGrid)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(section, forKey: .section)
        try c.encode(scriptInfo, forKey: .scriptInfo)
        try c.encode(styles, forKey: .styles)
        try c.encode(templates, forKey: .templates)
        try c.encode(lines, forKey: .lines)
        try c.encode(effects, forKey: .effects)
        // In an order, so the same song is always the same file.
        try c.encode(mutedLayers.sorted(), forKey: .mutedLayers)
        try c.encode(needsReapply, forKey: .needsReapply)
        // 19i: a song without them is the same file as before.
        try c.encodeIfPresent(choreography, forKey: .choreography)
        let own = lines.compactMap { line in lineChoreographyOverrides[line.id].map { LineOverride(line: line.id, choreography: $0) } }
        if !own.isEmpty { try c.encode(own, forKey: .lineChoreographyOverrides) }
        try c.encodeIfPresent(resting, forKey: .resting)
        // 19j: and so is one without vocalists that was not moved.
        try c.encodeIfPresent(cast, forKey: .cast)
        try c.encodeIfPresent(placement, forKey: .placement)
        if !castStyles.isEmpty { try c.encode(castStyles, forKey: .castStyles) }
        // 19k
        try c.encodeIfPresent(beatGrid, forKey: .beatGrid)
    }

    // MARK: What it is

    /// Whether the lyrics can be edited and the effect made anew. Otherwise only its finished rows are there.
    public var canReapply: Bool { !lines.isEmpty && (!templates.isEmpty || choreography != nil || hasVocalists) }
    /// 19i: whether the colors are those of a template. The app takes its own from the styles.
    private var hasTemplate: Bool { !templates.isEmpty && !lines.isEmpty }

    public var startMs: Int { (lines.map(\.startMs) + effects.map(\.startMs)).min() ?? 0 }
    public var endMs: Int { (lines.map(\.endMs) + effects.map(\.endMs)).max() ?? 0 }

    var resolution: KaraokeScriptResolution { KaraokeScriptResolution(info: scriptInfo) }
    public var playResX: Int { resolution.playRes.x }
    public var playResY: Int { resolution.playRes.y }

    // MARK: Layers

    public var layers: [ImportedKaraokeLayerSummary] {
        Dictionary(grouping: effects, by: \.karaokeLayer).map { ImportedKaraokeLayerSummary(layer: $0, rowCount: $1.count, isMuted: mutedLayers.contains($0)) }
            .sorted { $0.layer < $1.layer }
    }

    /// The rows that an export shows.
    public var shownEffects: [KaraokeScriptEvent] { mutedLayers.isEmpty ? effects : effects.filter { !mutedLayers.contains($0.karaokeLayer) } }

    /// Takes a layer out of the export, or puts it back.
    public mutating func setMuted(_ isMuted: Bool, layer: ImportedKaraokeLayer) {
        if isMuted { mutedLayers.insert(layer) } else { mutedLayers.remove(layer) }
    }

    /// Removes the rows of a layer. A template makes them again; mute the layer to keep them away for good.
    public mutating func deleteLayer(_ layer: ImportedKaraokeLayer) {
        effects.removeAll { $0.karaokeLayer == layer }
        mutedLayers.remove(layer)
    }

    // MARK: Time

    /// Moves the whole song, but not to before the start of the video.
    /// - Returns: How far it moved.
    @discardableResult public mutating func shift(byMs delta: Int) -> Int {
        guard !(lines.isEmpty && effects.isEmpty) else { return 0 }
        let delta = min(max(delta, -startMs), max(0, SubtitleTime.limit - endMs)), reapply = needsReapply
        guard delta != 0 else { return 0 }
        for index in lines.indices {
            lines[index].event.startMs += delta
            lines[index].event.endMs += delta
        }
        for index in effects.indices {
            effects[index].startMs += delta
            effects[index].endMs += delta
        }
        if var waiting = resting {
            for index in waiting.effects.indices {
                waiting.effects[index].startMs += delta
                waiting.effects[index].endMs += delta
            }
            resting = waiting
        }
        beatGrid = beatGrid?.moved(byMs: Double(delta))
        // The rows moved along, so they still belong to the lines.
        needsReapply = reapply
        return delta
    }

    // MARK: Colors

    /// The colors of the templates in the order that they appear in, or those of the rows if there are no templates.
    public var swatches: [ImportedKaraokeSwatch] {
        var counts: [String: Int] = [:], order: [String] = []
        for text in hasTemplate ? ownTemplates.map({ templates[$0].text }) : effects.map(\.text) {
            for color in ASSColorScanner.colors(in: text) {
                let hex = color.rgb
                if counts.updateValue(counts[hex, default: 0] + 1, forKey: hex) == nil { order.append(hex) }
            }
        }
        return order.map { ImportedKaraokeSwatch(hex: "#" + $0, count: counts[$0] ?? 0) }
    }

    /// Puts other colors in the place of some, all at once, so two of them can also trade places. Everything else of the effect stays
    /// as it is.
    /// - Parameter colors: From `#RRGGBB` to `#RRGGBB`.
    public mutating func replaceColors(_ colors: [String: String]) {
        func digits(_ hex: String) -> String? {
            let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
            return digits.count == 6 && digits.allSatisfy(\.isHexDigit) ? digits : nil
        }
        let pairs = colors.compactMap { from, to in digits(from).flatMap { from in digits(to).map { (from, $0) } } }
        let new = Dictionary(pairs) { first, _ in first }
        guard !new.isEmpty else { return }
        if hasTemplate {
            for index in ownTemplates { templates[index].text = ASSColorScanner.replace(new, in: templates[index].text) }
        } else {
            for index in effects.indices { effects[index].text = ASSColorScanner.replace(new, in: effects[index].text) }
        }
    }

    /// Without the code that runs for the whole script but belongs to another song by its style.
    private var ownTemplates: [Int] {
        let song = lines.lazy.compactMap { KaraokeSongKey(style: $0.event.style) }.first
        return templates.indices.filter { index in
            guard templates[index].isCodeOnce, let song, let other = KaraokeSongKey(style: templates[index].style) else { return true }
            return other == song
        }
    }
}

/// Finds `&HBBGGRR&` in the text of a line, also with an alpha before it or without the last `&`. An effect can have tens of
/// thousands of lines, so it reads bytes.
private enum ASSColorScanner {
    struct Color {
        /// Of the six digits.
        var range: Range<String.UTF8View.Index>
        /// `RRGGBB`
        var rgb: String
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte) }

    static func colors(in text: String) -> [Color] {
        let bytes = text.utf8
        var colors: [Color] = [], place = bytes.startIndex
        while let start = bytes[place...].firstIndex(of: UInt8(ascii: "&")) {
            place = bytes.index(after: start)
            guard place < bytes.endIndex, bytes[place] | 32 == UInt8(ascii: "h") else { continue }
            place = bytes.index(after: place)
            let digits = bytes[place...].prefix(while: isHexDigit)
            place = digits.endIndex
            guard digits.count == 6 || digits.count == 8, let rgb = String(digits.suffix(6)).map(swapped) else { continue }
            colors.append(Color(range: digits.suffix(6).startIndex..<digits.endIndex, rgb: rgb))
        }
        return colors
    }

    /// - Parameter new: From `RRGGBB` to `RRGGBB`.
    static func replace(_ new: [String: String], in text: String) -> String {
        var result = "", place = text.startIndex
        for color in colors(in: text) {
            guard let to = new[color.rgb] else { continue }
            result += text[place..<color.range.lowerBound] + swapped(to)
            place = color.range.upperBound
        }
        return place == text.startIndex ? text : result + text[place...]
    }

    /// `BBGGRR` as `RRGGBB`, and back.
    private static func swapped(_ digits: String) -> String {
        let digits = digits.uppercased()
        return String(digits.suffix(2) + digits.dropFirst(2).prefix(2) + digits.prefix(2))
    }
}

extension KaraokeScriptEvent {
    /// Whether the row draws a `\p` shape.
    var isDrawing: Bool {
        // Bytes, because an effect can have tens of thousands of rows. `\pos` and `\pbo` go on with a letter.
        var isTag = false, matched = 0
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "{"): (isTag, matched) = (true, 0)
            case UInt8(ascii: "}"): isTag = false
            case UInt8(ascii: "\\"): matched = 1
            case UInt8(ascii: "p"): matched = matched == 1 ? 2 : 0
            case UInt8(ascii: "1")...UInt8(ascii: "9") where matched == 2 && isTag: return true
            default: matched = 0
            }
        }
        return false
    }

    var karaokeLayer: ImportedKaraokeLayer { .init(number: layer, isDrawing: isDrawing) }
}

// MARK: - Which song

/// The song that a style is for by its name: `OP`, `ED2 Romaji`, `Opening-furigana`, `InsertKanji`.
struct KaraokeSongKey: Hashable {
    enum Kind: String { case op = "OP", ed = "ED", insert = "Insert Song" }

    var kind: Kind
    var number: String

    var name: String { number.isEmpty ? kind.rawValue : "\(kind.rawValue) \(number)" }
    var section: SongSection {
        switch kind {
        case .op: .op
        case .ed: .ed
        case .insert: .none
        }
    }

    init?(style: String) {
        // Words also begin at a capital letter or a digit after a small one.
        var words: [String] = [], last: Character = " "
        for character in style {
            guard character.isLetter || character.isNumber else {
                last = character
                continue
            }
            let starts = !(last.isLetter || last.isNumber) || last.isNumber != character.isNumber || (last.isLowercase && character.isUppercase)
            if starts { words.append("") }
            words[words.count - 1].append(character)
            last = character
        }
        for (place, word) in words.enumerated() {
            let kind: Kind
            switch word.lowercased() {
            case "op", "ops", "opening": kind = .op
            case "ed", "eds", "ending": kind = .ed
            case "insert", "inserts": kind = .insert
            default: continue
            }
            self.kind = kind
            let next = place + 1 < words.count ? words[place + 1] : ""
            number = Int(next).map(String.init) ?? ""
            return
        }
        return nil
    }
}
