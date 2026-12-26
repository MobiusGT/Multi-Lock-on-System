import Foundation

// MARK: - 19l The icons that someone imported

/// The file with the icons that were made from pictures, next to the saved presets and outside of `Cache/`. The pictures themselves are
/// not kept, and a preset that uses an icon has a copy of its own, so it still works on another Mac.
public struct KaraokeIconStore: Sendable, Equatable {
    /// More than anyone scrolls through.
    public static let maxIcons = 200
    static let maxBytes = 8 * 1_024 * 1_024

    public let url: URL

    public init(layout: ProjectStorageLayout) { url = layout.karaokeIconsURL }

    private struct File: Codable {
        var version = 1
        var icons: [CompositeVectorIcon]

        init(icons: [CompositeVectorIcon]) { self.icons = icons }

        /// An icon that can't be read is left out, and the others stay.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
            icons = try c.decode([Readable].self, forKey: .icons).compactMap(\.icon)
        }

        private struct Readable: Decodable {
            var icon: CompositeVectorIcon?
            init(from decoder: Decoder) { icon = try? CompositeVectorIcon(from: decoder) }
        }
    }

    /// The icons, or none when there is no file yet.
    ///
    /// A file that can't be read is put aside under another name, so the next save does not write over it.
    public func load() throws -> [CompositeVectorIcon] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return Self.unique(try JSONDecoder().decode(File.self, from: SafeFiles.read(url, limit: Self.maxBytes)).icons)
        } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("damaged-\(UUID().uuidString.prefix(8)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            throw error
        }
    }

    /// 20b: writes nothing that `load` would cut down or put aside. The file of before stays as it is then.
    public func save(_ icons: [CompositeVectorIcon]) throws {
        guard icons.count <= Self.maxIcons else { throw KaraokeIconStoreError.tooMany }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(File(icons: Self.unique(icons)))
        guard data.count <= Self.maxBytes else { throw KaraokeIconStoreError.tooLarge }
        try data.write(to: url, options: .atomic)
    }

    /// With a name of its own for each, because a list knows them by name. The names of the app's icons stay with those.
    public static func unique(_ icons: [CompositeVectorIcon]) -> [CompositeVectorIcon] {
        var taken = namesOfTheApp
        return icons.prefix(maxIcons).map { icon in
            var icon = icon
            icon.name = name(for: icon.name, taken: taken)
            taken.insert(icon.name)
            return icon
        }
    }

    public static let namesOfTheApp = Set((CompositeVectorIcon.builtIn + CompositeVectorIcon.settings + CompositeVectorIcon.bounceGuides + CompositeVectorIcon.foodAnimalBounceGuides + CompositeVectorIcon.thematicBounceGuides + CompositeVectorIcon.guidePackBatch1BounceGuides + CompositeVectorIcon.guidePackBatch2BounceGuides).map(\.name))

    /// `Logo`, then `Logo 2`.
    public static func name(for wanted: String, taken: Set<String>) -> String {
        let trimmed = String(wanted.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)), base = trimmed.isEmpty ? "Icon" : trimmed
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) } ?? base
    }
}

// MARK: - A picture of one icon

extension CompositeVectorIcon {
    /// Of the square video that `script` is for. The icon has twice its own size in it, so the squares of pixel art stay sharp.
    public static let previewSide = 432

    /// A script with nothing but this icon, in the middle of a square video. What a player draws of it is what a line will have.
    public var script: String {
        let middle = Self.previewSide / 2
        let events = inks().enumerated().map { place, ink in
            "Dialogue: \(place),0:00:00.00,0:00:01.00,Icon,,0,0,0,,{\\an5\\pos(\(middle),\(middle))\\1c\(ink.color ?? "&HFFFFFF&")\\1a\(ink.alpha())\\p1}\(ink.drawing)"
        }
        return ([
            "[Script Info]", "ScriptType: v4.00+", "PlayResX: \(Self.previewSide)", "PlayResY: \(Self.previewSide)", "LayoutResX: \(Self.previewSide)", "LayoutResY: \(Self.previewSide)",
            "ScaledBorderAndShadow: yes", "WrapStyle: 2", "", "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Icon,Helvetica,20,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,200,200,0,0,1,0,0,5,0,0,0,1", "", "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
        ] + events).joined(separator: "\n") + "\n"
    }
}

public enum KaraokeIconStoreError: Error, Equatable, LocalizedError, Sendable {
    case tooMany
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .tooMany: "My Icons can keep \(KaraokeIconStore.maxIcons) icons at most. Delete one that you no longer need."
        case .tooLarge: "They are larger than \(KaraokeIconStore.maxBytes / 1_048_576) MB together, the most that My Icons can keep. Delete one that you no longer need."
        }
    }
}
