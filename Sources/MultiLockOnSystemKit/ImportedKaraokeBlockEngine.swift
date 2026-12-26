import Foundation

public enum ImportedKaraokeError: Error, Equatable, LocalizedError, Sendable {
    case noTemplates, noLines, noEffect([String])

    public var errorDescription: String? {
        switch self {
        case .noTemplates: "This song has no karaoke template, so its effect can't be made again."
        case .noLines: "This song has no lyric lines that a karaoke template could be applied to."
        case .noEffect(let notes): (["The karaoke template made no lines, so the song keeps the ones it has."] + notes).joined(separator: " ")
        }
    }
}

// MARK: - 19d-3a Karaoke of imported scripts

/// Takes the karaoke of an `.ass` script apart into songs whose lyrics can be edited, makes their effects again, and puts them back.
public enum ImportedKaraokeBlockEngine {
    public struct Collapsed: Equatable, Sendable {
        /// In the order of the video.
        public var blocks: [ImportedKaraokeBlock]
        /// The script without the lines of the blocks, for the usual import.
        public var remainder: String
    }

    // MARK: Import

    /// A pause that is longer than this is between two songs.
    private static let songGapMs = 30_000

    public static func collapse(_ ass: String) -> Collapsed {
        let script = KaraokeScript(ass)
        var templates: [Int] = [], sources: [Int] = [], effects: [Int] = [], plain: [Int] = [], events: [Int: KaraokeScriptEvent] = [:]
        for (place, line) in script.lines.enumerated() {
            guard case .event(let event, _) = line else { continue }
            events[place] = event
            if event.isTemplate {
                templates.append(place)
            } else if event.isKaraokeSource {
                sources.append(place)
            } else if event.isGenerated {
                effects.append(place)
            } else if !event.isComment, event.effect.isEmpty {
                plain.append(place)
            }
        }
        // Aegisub also applies a template to lines that it was never applied to before.
        let templated = Set(templates.compactMap { events[$0] }.filter { !$0.isCodeOnce && !$0.isForAllStyles }.map(\.style))
        let hasTemplatesForAll = templates.contains { events[$0]?.isForAllStyles == true && events[$0]?.isCodeOnce == false }
        for place in plain {
            guard let event = events[place] else { continue }
            if templated.contains(event.style) || (hasTemplatesForAll && event.text.contains("\\k")) { sources.append(place) }
        }
        sources.sort()
        guard !(sources.isEmpty && effects.isEmpty) else { return Collapsed(blocks: [], remainder: ass) }

        var songs = songs(sources + effects, events)
        songs.sort { ($0.span.lowerBound, $0.name) < ($1.span.lowerBound, $1.name) }
        // A template goes to the songs that have its style, else to the song with that name, else to all of them.
        var used = Set<Int>(), shared: [Int] = []
        for place in templates {
            guard let template = events[place] else { continue }
            guard !template.isCodeOnce, !template.isForAllStyles else {
                shared.append(place)
                continue
            }
            let key = KaraokeSongKey(style: template.style)
            var owners = songs.indices.filter { songs[$0].styles.contains(template.style) }
            if owners.isEmpty { owners = songs.indices.filter { key == nil || songs[$0].key == key } }
            for owner in owners { songs[owner].templates.append(place) }
            if !owners.isEmpty { used.insert(place) }
        }
        // What is for the whole script goes to every song that can use it.
        let isEffect = Set(effects)
        for owner in songs.indices where !songs[owner].templates.isEmpty || !songs[owner].places.allSatisfy(isEffect.contains) {
            songs[owner].templates = (songs[owner].templates + shared).sorted()
            used.formUnion(shared)
        }

        let styles = script.styles.map(\.line)
        var names: [String: Int] = [:]
        let blocks = songs.map { song in
            let count = names[song.name, default: 0] + 1
            names[song.name] = count
            return ImportedKaraokeBlock(
                name: count == 1 ? song.name : "\(song.name) (\(count))", section: song.key?.section ?? .none, scriptInfo: script.info, styles: styles,
                templates: song.templates.compactMap { events[$0] },
                lines: song.places.filter { !isEffect.contains($0) }.compactMap { events[$0] }.map { ImportedKaraokeLine(event: $0) },
                effects: song.places.filter(isEffect.contains).compactMap { events[$0] }
            )
        }
        used.formUnion(sources)
        used.formUnion(effects)
        let rest = script.lines.enumerated().compactMap { place, line -> Substring? in
            guard !used.contains(place) else { return nil }
            switch line {
            case .event(_, let raw), .other(let raw): return raw
            }
        }
        return Collapsed(blocks: blocks, remainder: rest.joined(separator: "\n"))
    }

    private struct Song {
        var key: KaraokeSongKey?
        var name = ""
        var places: [Int] = []
        var templates: [Int] = []
        var styles: Set<String> = []
        var span = 0...0
    }

    /// Lines belong together when their styles name the same song, or when they are close to each other.
    private static func songs(_ places: [Int], _ events: [Int: KaraokeScriptEvent]) -> [Song] {
        var named: [KaraokeSongKey: [Int]] = [:], other: [(place: Int, event: KaraokeScriptEvent)] = [], keys: [String: KaraokeSongKey?] = [:]
        for place in places {
            guard let event = events[place] else { continue }
            let key = keys[event.style] ?? KaraokeSongKey(style: event.style)
            keys[event.style] = .some(key)
            if let key { named[key, default: []].append(place) } else { other.append((place, event)) }
        }
        func song(_ places: [Int], key: KaraokeSongKey?) -> Song {
            let own = places.sorted().compactMap { place in events[place].map { (place, $0) } }
            let start = own.map(\.1.startMs).min() ?? 0
            var song = Song(key: key, places: own.map(\.0), span: start...max(start, own.map(\.1.endMs).max() ?? 0))
            song.styles = Set(own.map(\.1.style))
            return song
        }
        var songs = named.map { song($1, key: $0) }
        // The rest, divided at the long pauses
        var clusters: [(places: [Int], span: ClosedRange<Int>)] = []
        for (place, event) in other.sorted(by: { ($0.event.startMs, $0.place) < ($1.event.startMs, $1.place) }) {
            let end = max(event.startMs, event.endMs)
            if let last = clusters.last, event.startMs - last.span.upperBound <= songGapMs {
                clusters[clusters.count - 1].places.append(place)
                clusters[clusters.count - 1].span = last.span.lowerBound...max(last.span.upperBound, end)
            } else {
                clusters.append(([place], event.startMs...end))
            }
        }
        for cluster in clusters {
            // Such as a "Kanji" style next to "OP Romaji"
            let overlaps = songs.indices.map { index in
                (index, min(songs[index].span.upperBound, cluster.span.upperBound) - max(songs[index].span.lowerBound, cluster.span.lowerBound))
            }
            if let (index, time) = overlaps.max(by: { $0.1 < $1.1 }), time > 0, time * 2 >= cluster.span.count - 1 {
                songs[index] = song(songs[index].places + cluster.places, key: songs[index].key)
            } else {
                songs.append(song(cluster.places, key: nil))
            }
        }
        for index in songs.indices { songs[index].name = songs[index].key?.name ?? "Song" }
        return songs
    }

    // MARK: Apply

    public struct Reapplied: Equatable, Sendable {
        public var block: ImportedKaraokeBlock
        /// Fonts of the effect that neither the attached files nor this Mac have. Letters are drawn with another font, so their places
        /// are not exact.
        public var missingFonts: [String]
        /// What the template said.
        public var notes: [String]
    }

    /// Makes the effect of a song again from its lyrics. The old rows of this song go, and nothing else changes.
    /// - Parameters:
    ///   - fonts: The attachments of the video or the font files of the project.
    ///   - sound: 19k: how loud the song is, in times of the video, for vocalists whose effects follow it. The rows keep what they made of it.
    public static func reapply(
        _ block: ImportedKaraokeBlock, fonts: [SubtitleFontFile] = [], video: KaraokeVideoShape = .init(), sound: KaraokeSoundEnvelope? = nil, limits: KaraokeLuaLimits = .song
    ) async throws -> Reapplied {
        guard !block.templates.isEmpty || block.choreography != nil || block.hasVocalists else { throw ImportedKaraokeError.noTemplates }
        guard !block.lines.isEmpty else { throw ImportedKaraokeError.noLines }
        // 19j: some lines are drawn by the app and others by a template.
        if block.hasVocalists { return try await staged(block, fonts: fonts, video: video, sound: sound, limits: limits) }
        // 19i: no script has to run for it.
        if block.choreography != nil { return try await choreographed(block, sound: sound) }
        var block = block
        block.wakeTemplate()
        // As Aegisub does: the source stays in the script as a comment.
        for index in block.lines.indices where !block.lines[index].event.isKaraokeSource {
            block.lines[index].event.isComment = true
            block.lines[index].event.effect = "karaoke"
        }
        let output = try await KaraokeLuaRuntime.apply(
            .init(info: block.scriptInfo, styles: block.styles, templates: block.templates, lines: block.lines.map(\.event), video: video), fonts: fonts,
            limits: limits
        )
        guard !output.rows.isEmpty else { throw ImportedKaraokeError.noEffect(output.notes) }
        block.styles = block.styles + furiganaStyles(for: output.rows, in: block.styles)
        block.effects = await placed(output.rows, block)
        block.needsReapply = false
        return Reapplied(block: block, missingFonts: output.missingFonts, notes: output.notes)
    }

    /// The styles that karaskel derives, if rows use them and the script doesn't have them.
    static func furiganaStyles(for rows: [KaraokeScriptEvent], in lines: [String]) -> [String] {
        let styles = lines.compactMap { KaraokeScriptStyle(line: $0) }, known = Set(styles.map(\.name)), used = Set(rows.map(\.style))
        return styles.map(\.furigana).filter { used.contains($0.name) && !known.contains($0.name) }.map(\.line)
    }

    /// Fonts that the song asks for and that are not there, to warn before the effect is made.
    public static func missingFonts(of block: ImportedKaraokeBlock, fonts: [SubtitleFontFile] = []) -> [String] {
        KaraokeFontCheck(attached: AttachedFonts(fonts), styles: block.styles).missingFonts(in: block.lines.map(\.event) + block.templates + block.effects)
    }

    // MARK: Script

    /// The song as a script of its own, for a preview or for Aegisub.
    public static func script(of block: ImportedKaraokeBlock, isMutedHidden: Bool = true) -> String {
        let resolution = block.resolution
        var info = block.scriptInfo
        for (key, value) in [("ScriptType", "v4.00+"), ("PlayResX", "\(resolution.playRes.x)"), ("PlayResY", "\(resolution.playRes.y)")]
        where !info.contains(where: { $0.lowercased().hasPrefix(key.lowercased() + ":") }) { info.append("\(key): \(value)") }
        let events = block.templates + block.lines.map(\.event) + (isMutedHidden ? block.shownEffects : block.effects)
        return (["[Script Info]"] + info + ["", "[V4+ Styles]", ASSExporter.styleFormatLine] + block.styles
            + ["", "[Events]", ASSExporter.eventFormatLine] + events.map(\.line)).joined(separator: "\n") + "\n"
    }
}

/// Looks up the fonts of styles and `\fn` tags.
struct KaraokeFontCheck {
    private var measurer: ScriptTextMeasurer
    private let styles: [String: ScriptTextMeasurer.Style]

    init(attached: AttachedFonts, styles: [String]) {
        measurer = ScriptTextMeasurer(attached: attached, playRes: (0, 0), layoutRes: (0, 0))
        self.styles = Dictionary(styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0.text) }) { first, _ in first }
    }

    func missingFonts(in events: [KaraokeScriptEvent]) -> [String] {
        var measurer = measurer, names: Set<String> = []
        for style in Set(events.filter { !$0.isCodeOnce }.map(\.style)) { if let text = styles[style] { measurer.noteFont(of: text) } }
        for event in events where event.text.contains("\\fn") {
            // An expression of a template can make the name, so only a plain one counts.
            for match in event.text.matches(of: /\\fn([^\\}!$]+)(?=[\\}])/) { names.insert(match.output.1.trimmingCharacters(in: .whitespaces)) }
        }
        for name in names where !name.isEmpty && name != "0" { measurer.noteFont(of: .init(fontName: name, fontSize: 100)) }
        return measurer.missingFonts.sorted()
    }
}

// MARK: - Export

/// The songs of an export: their styles, templates, lyrics and rows, for a script that has other lines too.
struct ImportedKaraokeExport {
    private(set) var styles: [String] = []
    private var events: [(event: KaraokeScriptEvent, style: String)] = []

    /// - Parameter lines: What the script has already. A style of another look with the same name gets a new one.
    init(_ blocks: [ImportedKaraokeBlock], after lines: [String]) {
        var known = Dictionary(lines.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0.line) }) { first, _ in first }
        var written: Set<KaraokeScriptEvent> = []
        for block in blocks {
            let rows = block.templates + block.lines.map(\.event) + block.shownEffects
            var used = Set(rows.map(\.style))
            for row in rows where row.text.contains("\\r") {
                for match in row.text.matches(of: /\\r([^\\}!$]+)(?=[\\}])/) { used.insert(String(match.output.1)) }
            }
            var names: [String: String] = [:]
            for style in block.styles.compactMap({ KaraokeScriptStyle(line: $0) }) where used.contains(style.name) && names[style.name] == nil {
                // Furigana finds its style by the name of the other one.
                let isFurigana = style.name.hasSuffix(KaraokeScriptStyle.furiganaSuffix)
                let base = isFurigana ? String(style.name.dropLast(KaraokeScriptStyle.furiganaSuffix.count)) : style.name
                var copy = style, number = 2
                if isFurigana, let renamed = names[base], renamed != base { copy.name = renamed + KaraokeScriptStyle.furiganaSuffix }
                while let other = known[copy.name], other != copy.line {
                    copy.name = "\(base) \(number)" + (isFurigana ? KaraokeScriptStyle.furiganaSuffix : "")
                    number += 1
                }
                names[style.name] = copy.name
                if known.updateValue(copy.line, forKey: copy.name) == nil { styles.append(copy.line) }
            }
            var own: Set<KaraokeScriptEvent> = []
            let changed = names.filter { $0.key != $0.value }.sorted { $0.key < $1.key }
            for row in rows {
                var row = row
                for (old, new) in changed where row.text.contains(old) {
                    for end in ["\\", "}"] { row.text = row.text.replacingOccurrences(of: "\\r\(old)\(end)", with: "\\r\(new)\(end)") }
                    if row.isTemplate { row.text = row.text.replacingOccurrences(of: "\"\(old)\"", with: "\"\(new)\"") }
                }
                // Code for the whole script is in each of its songs.
                let style = names[row.style] ?? row.style
                if row.isTemplate {
                    var line = row
                    line.style = style
                    guard !written.contains(line) else { continue }
                    own.insert(line)
                }
                events.append((row, style))
            }
            written.formUnion(own)
        }
    }

    func eventLines(offsetMs: Int) -> [String] { events.map { $0.event.line(offsetMs: $0.event.isTemplate ? 0 : offsetMs, style: $0.style) } }

    /// The lines of an export that no song shows already.
    static func uncovered(_ cues: [ExportableSubtitleCue], by blocks: [ImportedKaraokeBlock]) -> [ExportableSubtitleCue] {
        let shown = SongLineIndex(blocks.filter { !$0.shownEffects.isEmpty })
        return cues.filter { shown.lines(like: .init($0)).isEmpty }
    }
}

/// Finds the lines of songs that are the same as a line of the app.
private struct SongLineIndex {
    /// A line of the app or of a song.
    struct Line {
        var text: String
        var startMs: Int
        var endMs: Int
        /// When its first letter is sung. A lead-in moves the start of a line and never this.
        var sungMs: Int
        var cueID: UUID?

        init(text: String, startMs: Int, endMs: Int, pauseBeforeMs: Int, cueID: UUID?) {
            (self.text, self.startMs, self.endMs, sungMs, self.cueID) = (text, startMs, max(startMs, endMs), startMs + pauseBeforeMs, cueID)
        }

        init(_ cue: ExportableSubtitleCue) {
            self.init(text: cue.text, startMs: cue.startMs, endMs: cue.endMs, pauseBeforeMs: cue.karaoke?.pauseBeforeMs ?? 0, cueID: cue.cueID)
        }
    }

    private var known: [String: [(id: UUID, line: Line)]] = [:]

    private static func key(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    init(_ blocks: [ImportedKaraokeBlock]) {
        for block in blocks {
            for line in block.lines {
                let karaoke = line.karaoke
                known[Self.key(karaoke.text), default: []].append(
                    (line.id, Line(text: "", startMs: line.startMs, endMs: line.endMs, pauseBeforeMs: karaoke.pauseBeforeMs, cueID: line.sourceCueID))
                )
            }
        }
    }

    /// Up to a frame apart, because a line of the app can be on frames and one of a script in hundredths of a second.
    ///
    /// 20b: a line that a song was made of is that one wherever it is. The others start together, or are sung together.
    func lines(like wanted: Line) -> [UUID] {
        func isNear(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= 42 }
        return (known[Self.key(wanted.text)] ?? []).filter { _, line in
            if let id = wanted.cueID, id == line.cueID { return true }
            return isNear(line.endMs, wanted.endMs) && (isNear(line.startMs, wanted.startMs) || isNear(line.sungMs, wanted.sungMs))
        }.map(\.id)
    }
}

// MARK: - 19d-3b A song in the app

extension ImportedKaraokeBlock {
    /// A line of the app that a song can show, with its locks.
    public struct LockedCue: Sendable {
        public var text: String
        public var startMs: Int
        public var endMs: Int
        public var locks: CueLockFlags
        /// 20b: until its first syllable is sung.
        public var pauseBeforeMs: Int
        public var cueID: UUID?

        public init(text: String, startMs: Int, endMs: Int, locks: CueLockFlags, pauseBeforeMs: Int = 0, cueID: UUID? = nil) {
            (self.text, self.startMs, self.endMs, self.locks, self.pauseBeforeMs, self.cueID) = (text, startMs, endMs, locks, pauseBeforeMs, cueID)
        }
    }

    /// The locks of the lyric lines, by their `id`. A line has the ones of the same line in Sub Review.
    public func locks(from cues: [LockedCue]) -> [UUID: CueLockFlags] {
        let locked = cues.filter { !$0.locks.isEmpty }
        guard !locked.isEmpty else { return [:] }
        let index = SongLineIndex([self])
        var locks: [UUID: CueLockFlags] = [:]
        for cue in locked {
            let line = SongLineIndex.Line(text: cue.text, startMs: cue.startMs, endMs: cue.endMs, pauseBeforeMs: cue.pauseBeforeMs, cueID: cue.cueID)
            for id in index.lines(like: line) { locks[id, default: []].formUnion(cue.locks) }
        }
        return locks
    }

    /// The lyrics in the order of the song. Lines that are sung at the same time, such as the romaji and its translation, are together.
    public var pairedLines: [[ImportedKaraokeLine]] {
        var groups: [[ImportedKaraokeLine]] = []
        for line in lines.enumerated().sorted(by: { ($0.element.startMs, $0.offset) < ($1.element.startMs, $1.offset) }).map(\.element) {
            // Of the last few, because a long line can have a short one of another part of the song in it.
            let place = groups.indices.suffix(4).last { index in
                guard let first = groups[index].first, !groups[index].contains(where: { $0.event.style == line.event.style }) else { return false }
                let shared = min(first.endMs, line.endMs) - max(first.startMs, line.startMs)
                return shared > 0 && shared * 5 >= max(first.endMs - first.startMs, line.endMs - line.startMs) * 4
            }
            if let place { groups[place].append(line) } else { groups.append([line]) }
        }
        return groups
    }

    /// The song with only the rows that are on screen at some time, for a preview of one line.
    public func excerpt(_ times: ClosedRange<Int>) -> Self {
        var copy = self
        copy.templates = []
        copy.effects = effects.filter { $0.endMs > times.lowerBound && $0.startMs < times.upperBound }
        return copy
    }

    /// Whether the song has this line, so an export shows its rows in place of the line.
    public func shows(text: String, startMs: Int, endMs: Int, pauseBeforeMs: Int = 0, cueID: UUID? = nil) -> Bool {
        !shownEffects.isEmpty && !SongLineIndex([self]).lines(like: .init(text: text, startMs: startMs, endMs: endMs, pauseBeforeMs: pauseBeforeMs, cueID: cueID)).isEmpty
    }

    /// 20b: whether every line of the song is one of these, so a song of them is this one again.
    public func consists(of cues: [ExportableSubtitleCue]) -> Bool {
        let index = SongLineIndex([self]), found = Set(cues.flatMap { index.lines(like: .init($0)) })
        return !lines.isEmpty && lines.allSatisfy { found.contains($0.id) }
    }
}

/// What a song consists of. An effect can have tens of thousands of rows, so this is counted away from the main thread.
public struct ImportedKaraokeSummary: Equatable, Sendable {
    public var lineCount: Int
    public var rowCount: Int
    public var layers: [ImportedKaraokeLayerSummary]
    public var swatches: [ImportedKaraokeSwatch]
    public var missingFonts: [String]

    public init(_ block: ImportedKaraokeBlock, fonts: [SubtitleFontFile] = []) {
        (lineCount, rowCount, layers, swatches) = (block.lines.count, block.effects.count, block.layers, block.swatches)
        missingFonts = ImportedKaraokeBlockEngine.missingFonts(of: block, fonts: fonts)
    }

    /// `24 lines · 3,218 fx rows · 6 layers`
    public var label: String {
        func count(_ number: Int, _ noun: String) -> String {
            "\(number.formatted(.number.locale(Locale(identifier: "en_US")))) \(noun)\(number == 1 ? "" : "s")"
        }
        return [lineCount > 0 ? count(lineCount, "line") : "No lyrics", count(rowCount, "fx row"), count(layers.count, "layer")].joined(separator: " · ")
    }
}

extension ImportedKaraokeBlockEngine {
    /// Songs that are drawn for another size than the first one. A script has only one size, so these would be at wrong places.
    public static func otherSizes(_ blocks: [ImportedKaraokeBlock]) -> [ImportedKaraokeBlock] {
        guard let first = blocks.first else { return [] }
        return blocks.filter { $0.resolution != first.resolution }
    }
}
