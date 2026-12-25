import Foundation

// MARK: - 19j Presets that people make

/// What a saved preset brings besides an animation and colors.
public struct KaraokePresetExtras: Codable, Equatable, Hashable, Sendable {
    /// The pack that it belongs to. Empty for one that stands alone.
    public var pack: String
    public var author: String
    public var notes: String
    public var tags: [String]
    /// The font, the size and the edges. Nil leaves those of a line as they are. Its animation and its colors do not count.
    public var style: KaraokeStyle?
    /// The vocalists that a song gets from it.
    public var vocalists: [KaraokeVocalistStyleProfile]
    /// `code` and `template` lines of Aegisub, for a song.
    public var templates: [KaraokeScriptEvent]

    public init(
        pack: String = "", author: String = "", notes: String = "", tags: [String] = [], style: KaraokeStyle? = nil, vocalists: [KaraokeVocalistStyleProfile] = [],
        templates: [KaraokeScriptEvent] = []
    ) {
        (self.pack, self.author, self.notes, self.tags) = (pack, author, notes, tags)
        (self.style, self.vocalists, self.templates) = (style?.animated(.none), vocalists, templates)
    }

    public var isEmpty: Bool { self == Self() }
    /// Whether it can change a whole song and not only single lines.
    public var isForSongs: Bool { !vocalists.isEmpty || !templates.isEmpty }

    private enum CodingKeys: String, CodingKey { case pack, author, notes, tags, style, vocalists, templates }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys) -> Value? { try? c.decodeIfPresent(Value.self, forKey: key) }
        self.init(
            pack: read(.pack) ?? "", author: read(.author) ?? "", notes: read(.notes) ?? "", tags: read(.tags) ?? [], style: read(.style),
            vocalists: read(.vocalists) ?? [], templates: read(.templates) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func words(_ text: String, _ key: CodingKeys) throws { if !text.isEmpty { try c.encode(text, forKey: key) } }
        try words(pack, .pack)
        try words(author, .author)
        try words(notes, .notes)
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
        try c.encodeIfPresent(style, forKey: .style)
        if !vocalists.isEmpty { try c.encode(vocalists, forKey: .vocalists) }
        if !templates.isEmpty { try c.encode(templates, forKey: .templates) }
    }
}

extension KaraokeAnimationPreset {
    /// The pack of a saved one. Empty without one.
    public var pack: String { extras?.pack ?? "" }

    /// The same preset in another pack.
    public func inPack(_ name: String) -> Self {
        var extras = extras ?? KaraokePresetExtras()
        extras.pack = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(name: self.name, fill: fill, animation: animation, palette: palette, extras: extras)
    }

    /// The pictures of its slots.
    public var icons: [CompositeVectorIcon] {
        ([animation] + (extras?.vocalists.map(\.style.animation) ?? [])).flatMap { [$0.guideIcon, $0.particles?.icon, $0.backdrop?.icon].compactMap(\.self) }
    }

    /// The font, the size and the edges of its style on a line, and the colors of its palette.
    public func dressing(_ style: KaraokeStyle) -> KaraokeStyle {
        let look = extras?.style.map { $0.dressing(style) } ?? style
        return palette?.color(look) ?? look
    }
}

extension KaraokeStyle {
    /// A line with this font, size and edges. It keeps its colors and its animation.
    public func dressing(_ line: KaraokeStyle) -> KaraokeStyle {
        var copy = line
        (copy.name, copy.fontName, copy.fontSize, copy.isBold, copy.isItalic) = (name, fontName, fontSize, isBold, isItalic)
        (copy.outlineWidth, copy.shadowDepth, copy.glowSize) = (outlineWidth, shadowDepth, glowSize)
        if glowHex.isEmpty { copy.glowHex = "" } else if copy.glowHex.isEmpty { copy.glowHex = glowHex }
        return copy
    }
}

// MARK: - Presets and songs

extension ImportedKaraokeBlock {
    /// What a line of the song looks like without an effect, as a start for a vocalist.
    public func look(of line: UUID? = nil) -> KaraokeStyle {
        let known = styles.compactMap { KaraokeScriptStyle(line: $0) }, name = (lines.first { $0.id == line } ?? lines.first)?.event.style
        guard let style = known.first(where: { $0.name == name }) ?? known.first, playResY > 0 else { return KaraokeStyle() }
        // A style of the app is made for a picture that is 1080 pixels high.
        let scale = 1_080 / Double(playResY)
        func part(_ value: Double) -> Double { (value * scale * 10).rounded() / 10 }
        return KaraokeStyle(
            name: style.name, fontName: style.text.fontName, fontSize: (style.text.fontSize * scale).rounded(), isBold: style.text.bold, isItalic: style.text.italic,
            primaryHex: style.primaryHex, secondaryHex: style.secondaryHex, outlineHex: style.outlineHex, outlineWidth: part(style.outline), shadowDepth: part(style.shadow)
        )
    }

    /// Gives the song the script of a preset. Its rows are for the styles of this song then.
    public mutating func adoptTemplates(_ rows: [KaraokeScriptEvent]) {
        var names: [String] = []
        for line in lines where !names.contains(line.event.style) { names.append(line.event.style) }
        let isGeneral: (KaraokeScriptEvent) -> Bool = { $0.isCodeOnce || $0.isForAllStyles }
        let own = rows.filter { !isGeneral($0) }, known = Set(names)
        // A script that was saved from this song knows its styles.
        guard !own.isEmpty, !own.allSatisfy({ known.contains($0.style) }) else { return templates = rows }
        templates = rows.filter(isGeneral) + names.flatMap { name in
            own.map { row in
                var row = row
                row.style = name
                return row
            }
        }
    }
}

// MARK: - Taking presets in

/// What happens to a preset whose name is there already.
public enum KaraokePresetConflict: String, CaseIterable, Sendable {
    case keepBoth, replace, skip

    public var title: String {
        switch self {
        case .keepBoth: "Keep Both"
        case .replace: "Replace Existing"
        case .skip: "Skip"
        }
    }
}

public enum KaraokePresetLibrary {
    /// How many of the new ones have a name that is taken.
    public static func conflicts(_ new: [KaraokeAnimationPreset], with saved: [KaraokeAnimationPreset]) -> [String] {
        let taken = Set(saved.map(\.name))
        return new.map(\.name).filter(taken.contains)
    }

    public struct Merge: Equatable, Sendable {
        public var presets: [KaraokeAnimationPreset]
        /// The names that the new ones have now.
        public var added: [String] = []
        public var replaced: [String] = []
        public var skipped: [String] = []
    }

    /// The saved presets with some new ones. Nothing that is there changes, except with `.replace`.
    public static func merge(_ new: [KaraokeAnimationPreset], into saved: [KaraokeAnimationPreset], onConflict conflict: KaraokePresetConflict = .keepBoth) -> Merge {
        var merge = Merge(presets: saved)
        var taken = Set((saved + new).map(\.name))
        for preset in new {
            guard let place = merge.presets.firstIndex(where: { $0.name == preset.name }) else {
                merge.presets.append(preset)
                merge.added.append(preset.name)
                continue
            }
            // The same preset once more is not a second one.
            if merge.presets[place] == preset || conflict == .skip {
                merge.skipped.append(preset.name)
            } else if conflict == .replace {
                merge.presets[place] = preset
                merge.replaced.append(preset.name)
            } else {
                var copy = preset
                copy.name = KaraokeAnimationPreset.copyName(of: preset.name, taken: taken)
                taken.insert(copy.name)
                merge.presets.append(copy)
                merge.added.append(copy.name)
            }
        }
        return merge
    }
}

// MARK: - Where they are

/// The file of the saved presets, next to `Projects/`. It is a `.gatx` pack like the ones that people share, and nothing that empties
/// `Cache/` touches it.
public struct KaraokePresetStore: Sendable, Equatable {
    public let url: URL

    public init(layout: ProjectStorageLayout) { url = layout.karaokePresetsURL }

    /// The saved presets. Nil when there is no file yet.
    ///
    /// A file that can't be read is put aside under another name, so the next save does not write over it.
    public func load() throws -> [KaraokeAnimationPreset]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try KaraokeGATXCodec.decode(SafeFiles.read(url, limit: KaraokeGATXCodec.maxStoreBytes), isStore: true).presets
        } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("damaged-\(UUID().uuidString.prefix(8)).gatx")
            try? FileManager.default.moveItem(at: url, to: aside)
            throw error
        }
    }

    public func save(_ presets: [KaraokeAnimationPreset]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try KaraokeGATXCodec.encode(.init(name: "Karaoke Presets", isPack: true, presets: presets), isStore: true).write(to: url, options: .atomic)
    }
}
