import Foundation

// MARK: - 19j Karaoke presets as a file

/// Why a `.gatx` file can't be used.
public enum KaraokeGATXError: Error, Equatable, LocalizedError, Sendable {
    case notAPresetFile(String)
    case tooLarge
    /// It is no JSON, or some other JSON.
    case notGATX
    case newerVersion(Int)
    case noPresets
    /// 20b: what would be written is more than what is read again.
    case tooLargeToSave(Int)
    case tooManyPresets(Int)

    public var errorDescription: String? {
        switch self {
        case .notAPresetFile(let name): "“\(name)” isn’t a karaoke preset file. Choose a .gatx file."
        case .tooLarge: "This file is larger than \(KaraokeGATXCodec.maxBytes / 1_048_576) MB, so it isn’t a karaoke preset file."
        case .notGATX: "This file has no karaoke presets that Multi Lock-on System can read."
        case .newerVersion(let version): "This file was made with a newer version of Multi Lock-on System (format \(version))."
        case .noPresets: "None of the presets in this file could be read."
        case .tooLargeToSave(let bytes): "They are larger than \(bytes / 1_048_576) MB together, the most that one file can hold. Delete a few that you no longer need."
        case .tooManyPresets(let limit): "One file can hold \(limit) presets at most. Share them in several packs."
        }
    }
}

/// Reads and writes `.gatx`: one karaoke preset or a pack of them as UTF-8 JSON.
///
/// A file comes from anywhere, so nothing in it is taken as it is. Numbers are put into their ranges, icons are cut down to
/// `CompositeVectorIcon`'s limits, and effects that this version does not know are left out. Lyrics never go into a file, and of a script
/// only `code` and `template` lines come out of one. Those only ever run in the sandbox of `KaraokeLuaRuntime`.
public enum KaraokeGATXCodec {
    public static let pathExtension = "gatx"
    public static let format = "mls-gatx"
    public static let schemaVersion = 1
    public static let maxBytes = 5 * 1_048_576
    public static let maxPresets = 1_000
    /// The file of all saved presets can hold many packs.
    static let maxStoreBytes = 64 * 1_048_576
    static let maxTemplateRows = 400
    static let maxTemplateBytes = 512 * 1_024

    /// What is in a file.
    public struct Document: Equatable, Sendable {
        public var name: String
        public var author: String
        public var notes: String
        /// Whether it is a pack. A pack can have only one preset.
        public var isPack: Bool
        public var presets: [KaraokeAnimationPreset]
        /// What was changed to make it safe, in words for people.
        public var changes: [String] = []

        public init(name: String, author: String = "", notes: String = "", isPack: Bool, presets: [KaraokeAnimationPreset]) {
            (self.name, self.author, self.notes, self.isPack, self.presets) = (name, author, notes, isPack, presets)
        }

        /// One preset alone.
        public init(_ preset: KaraokeAnimationPreset) {
            self.init(name: preset.name, author: preset.extras?.author ?? "", notes: preset.extras?.notes ?? "", isPack: false, presets: [preset])
        }

        /// The presets as they are saved. Those of a pack say so.
        public var library: [KaraokeAnimationPreset] { isPack ? presets.map { $0.pack.isEmpty ? $0.inPack(name) : $0 } : presets }

        /// `Neon Pack.gatx`
        public var fileName: String {
            let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)).joined(separator: "-")
                .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
            return "\(clean.isEmpty ? "Karaoke Presets" : String(clean.prefix(80))).\(KaraokeGATXCodec.pathExtension)"
        }
    }

    // MARK: Files

    /// Whether a file has the extension, in small or in capital letters.
    public static func accepts(_ url: URL) -> Bool { url.isFileURL && url.pathExtension.lowercased() == pathExtension }

    public static func read(_ url: URL) throws -> Document {
        guard accepts(url) else { throw KaraokeGATXError.notAPresetFile(url.lastPathComponent) }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw KaraokeGATXError.tooLarge }
        return try decode(SafeFiles.read(url.resolvingSymlinksInPath(), limit: maxBytes))
    }

    public static func write(_ document: Document, to url: URL) throws { try encode(document).write(to: url, options: .atomic) }

    // MARK: JSON

    private struct Head: Decodable {
        var format: String
        var schemaVersion: Int
    }

    private struct Body: Codable {
        var format: String
        var schemaVersion: Int
        /// `preset` or `pack`
        var kind: String
        var name: String
        var author: String?
        var notes: String?
        var presets: [KaraokeAnimationPreset]

        init(_ document: Document) {
            (format, schemaVersion, kind) = (KaraokeGATXCodec.format, KaraokeGATXCodec.schemaVersion, document.isPack ? "pack" : "preset")
            (name, author, notes) = (document.name, document.author.isEmpty ? nil : document.author, document.notes.isEmpty ? nil : document.notes)
            presets = document.presets
        }
    }

    private struct Reader: Decodable {
        struct Item: Decodable {
            var preset: KaraokeAnimationPreset?
            init(from decoder: Decoder) { preset = try? KaraokeAnimationPreset(from: decoder) }
        }

        private enum CodingKeys: String, CodingKey { case kind, name, author, notes, presets }

        var kind = "", name = "", author = "", notes = ""
        var items: [Item] = []

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
            (kind, name, author, notes) = (text(.kind), text(.name), text(.author), text(.notes))
            items = try c.decode([Item].self, forKey: .presets)
        }
    }

    /// The same presets are always the same file.
    public static func encode(_ document: Document) throws -> Data { try encode(document, isStore: false) }

    /// 20b: writes only what `decode` reads again as it is: safe presets, each with a name of its own, and not more or larger than it takes.
    static func encode(_ document: Document, isStore: Bool) throws -> Data {
        guard isStore || document.presets.count <= maxPresets else { throw KaraokeGATXError.tooManyPresets(maxPresets) }
        var document = document
        document.presets = named(document.presets.map { shared(safe($0), isStore: isStore) }, usual: document.name)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Body(document))
        let limit = isStore ? maxStoreBytes : maxBytes
        guard data.count <= limit else { throw KaraokeGATXError.tooLargeToSave(limit) }
        return data
    }

    public static func decode(_ data: Data) throws -> Document { try decode(data, isStore: false) }

    static func decode(_ data: Data, isStore: Bool) throws -> Document {
        guard data.count <= (isStore ? maxStoreBytes : maxBytes) else { throw KaraokeGATXError.tooLarge }
        // A byte order mark is no part of the text.
        let data = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard String(validating: data, as: UTF8.self) != nil, let head = try? JSONDecoder().decode(Head.self, from: data), head.format == format, head.schemaVersion >= 1 else {
            throw KaraokeGATXError.notGATX
        }
        guard head.schemaVersion <= schemaVersion else { throw KaraokeGATXError.newerVersion(head.schemaVersion) }
        guard let reader = try? JSONDecoder().decode(Reader.self, from: data) else { throw KaraokeGATXError.notGATX }

        let limit = isStore ? Int.max : maxPresets
        var document = Document(name: cleaned(reader.name, 80), author: cleaned(reader.author, 80), notes: cleaned(reader.notes, 2_000, lines: true), isPack: reader.kind == "pack" || reader.items.count > 1, presets: [])
        document.presets = named(reader.items.prefix(limit).compactMap { $0.preset.map(safe) }, usual: document.name)
        guard isStore || !document.presets.isEmpty else { throw KaraokeGATXError.noPresets }
        if document.name.isEmpty { document.name = document.presets.first?.name ?? "" }
        if !isStore { document.changes = changes(data, reader, document) }
        return document
    }

    /// Each with a name that no other one has.
    private static func named(_ presets: [KaraokeAnimationPreset], usual: String) -> [KaraokeAnimationPreset] {
        var names: Set<String> = []
        return presets.map { preset in
            var preset = preset
            if preset.name.isEmpty { preset.name = usual.isEmpty ? "Imported" : usual }
            if names.contains(preset.name) { preset.name = KaraokeAnimationPreset.copyName(of: preset.name, taken: names) }
            names.insert(preset.name)
            return preset
        }
    }

    // MARK: Changes

    private static func changes(_ data: Data, _ reader: Reader, _ document: Document) -> [String] {
        var changes: [String] = []
        let unread = reader.items.prefix(maxPresets).count { $0.preset == nil }, extra = reader.items.count - min(reader.items.count, maxPresets)
        if extra > 0 { changes.append("Only the first \(maxPresets) presets were read. \(extra) are left out.") }
        if unread > 0 { changes.append("\(unread) \(unread == 1 ? "preset" : "presets") could not be read.") }
        // What is not there again after reading was cut down, or is something of a newer version.
        let raw = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["presets"] as? [Any] ?? []
        let readable = zip(raw, reader.items).filter { $0.1.preset != nil }.map(\.0)
        var adjustedRecipes = false
        var packFields = Set<String>()
        let adjusted = zip(readable, document.presets).filter { source, preset in
            guard var source = source as? [String: Any], let data = try? JSONEncoder().encode(preset), let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
            // Another name for the second one of two is no loss.
            source["name"] = nil
            if let recipes = (source["animation"] as? [String: Any])?["customRecipes"],
               !holds((result["animation"] as? [String: Any])?["customRecipes"], recipes) {
                adjustedRecipes = true
            }
            if let effects = (source["animation"] as? [String: Any])?["packSungFX"],
               !holds((result["animation"] as? [String: Any])?["packSungFX"], effects) {
                packFields.insert("packSungFX")
            }
            func guide(_ object: [String: Any]) -> [String: Any]? {
                (object["animation"] as? [String: Any])?["guideMotion"] as? [String: Any]
            }
            func transition(_ object: [String: Any]) -> [String: Any]? {
                let animation = object["animation"] as? [String: Any]
                let choreography = animation?["choreography"] as? [String: Any]
                return choreography?["transition"] as? [String: Any]
            }
            for slot in ["packHandoff", "packEntryTransition", "packExitTransition"] {
                guard let raw = transition(source)?[slot] else { continue }
                let safe = transition(result)?[slot] as? [String: Any]
                guard let spec = raw as? [String: Any], !spec.isEmpty else {
                    packFields.insert(slot)
                    continue
                }
                for (key, value) in spec where !holds(safe?[key], value) {
                    packFields.insert("\(slot).\(cleaned(key, 48))")
                }
            }
            for slot in ["packMovement", "packTrail"] {
                guard let spec = guide(source)?[slot] as? [String: Any] else { continue }
                let safe = guide(result)?[slot] as? [String: Any]
                for (key, value) in spec where !holds(safe?[key], value) {
                    packFields.insert("\(slot).\(cleaned(key, 48))")
                }
            }
            return !holds(result, source)
        }.map(\.1.name)
        if !packFields.isEmpty { changes.append("Adjusted pack settings for \(packFields.sorted().prefix(12).joined(separator: ", ")).") }
        if adjustedRecipes { changes.append("Custom recipes were adjusted. Each preset keeps up to four recipes with three emitters each and supported settings.") }
        if !adjusted.isEmpty {
            changes.append("Adjusted to the limits of this version: \(adjusted.prefix(5).joined(separator: ", "))\(adjusted.count > 5 ? " and \(adjusted.count - 5) more" : "").")
        }
        return changes
    }

    /// Whether everything in `source` is also in `result`. What was left out in the file may have its usual value.
    private static func holds(_ result: Any?, _ source: Any) -> Bool {
        switch source {
        case let source as [String: Any]:
            guard let result = result as? [String: Any] else { return source.isEmpty }
            return source.allSatisfy { holds(result[$0.key], $0.value) }
        case let source as [Any]:
            guard let result = result as? [Any] else { return source.isEmpty }
            return source.count == result.count && zip(result, source).allSatisfy { holds($0, $1) }
        case let source as String: return source.isEmpty && result == nil || (result as? String)?.lowercased() == source.lowercased()
        case let source as NSNumber: return (result as? NSNumber).map { abs($0.doubleValue - source.doubleValue) < 1e-6 } == true
        default: return true
        }
    }

    // MARK: Limits

    /// A name for one line of a script: without a comma, braces or anything that ends the line.
    static func cleaned(_ text: String, _ limit: Int, lines: Bool = false) -> String {
        let allowed = String(String.UnicodeScalarView(text.unicodeScalars.filter { lines && $0 == "\n" || !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) }))
        return String(allowed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Without what belongs to the show of the person who shares it.
    private static func shared(_ preset: KaraokeAnimationPreset, isStore: Bool) -> KaraokeAnimationPreset {
        guard !isStore, var extras = preset.extras else { return preset }
        extras.templates = templates(extras.templates)
        extras.vocalists = extras.vocalists.map { profile in
            var profile = profile
            (profile.characterID, profile.templates) = (nil, templates(profile.templates))
            return profile
        }
        return KaraokeAnimationPreset(name: preset.name, fill: preset.fill, animation: preset.animation, palette: preset.palette, extras: extras)
    }

    /// Every value within its range.
    static func safe(_ preset: KaraokeAnimationPreset) -> KaraokeAnimationPreset {
        var extras = preset.extras
        if var own = extras {
            (own.pack, own.author, own.notes) = (cleaned(own.pack, 80), cleaned(own.author, 80), cleaned(own.notes, 2_000, lines: true))
            own.tags = Array(own.tags.map { cleaned($0, 40) }.filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(12))
            own.style = own.style.map(safe)
            var ids: Set<UUID> = []
            own.vocalists = own.vocalists.prefix(KaraokeVocalistCast.maxProfiles).map { profile in
                var profile = profile
                // Lines are given out by this number, so two vocalists can't have the same one.
                if !ids.insert(profile.id).inserted { profile.id = UUID() }
                profile.name = cleaned(profile.name, 80)
                if profile.name.isEmpty { profile.name = "Vocalist" }
                (profile.style, profile.templates) = (safe(profile.style), templates(profile.templates))
                return profile
            }
            own.templates = templates(own.templates)
            extras = own
        }
        return KaraokeAnimationPreset(name: cleaned(preset.name, 80), fill: preset.fill, animation: safe(preset.animation), palette: preset.palette.flatMap(safe), extras: extras)
    }

    private static func safe(_ palette: KaraokeColorPalette) -> KaraokeColorPalette? {
        let colors = [palette.sungHex, palette.nextHex, palette.outlineHex, palette.particleHex, palette.accentHex]
        guard colors.allSatisfy({ ASSExporter.assColorCode(fromHex: $0) != nil }) else { return nil }
        var palette = palette
        palette.name = cleaned(palette.name, 80)
        return palette
    }

    private static func safe(_ style: KaraokeStyle) -> KaraokeStyle {
        let usual = KaraokeStyle()
        func color(_ hex: String, _ usual: String) -> String { ASSExporter.assColorCode(fromHex: hex) == nil ? usual : hex }
        func number(_ value: Double, _ range: ClosedRange<Double>, _ usual: Double) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual }
        let name = cleaned(style.name, 80), font = cleaned(style.fontName, 80).filter { !",{}\\".contains($0) }
        return KaraokeStyle(
            name: name.isEmpty ? usual.name : name, fontName: font.isEmpty ? usual.fontName : font, fontSize: number(style.fontSize, 8...300, usual.fontSize), isBold: style.isBold,
            isItalic: style.isItalic, primaryHex: color(style.primaryHex, usual.primaryHex), secondaryHex: color(style.secondaryHex, usual.secondaryHex),
            outlineHex: color(style.outlineHex, usual.outlineHex), glowHex: color(style.glowHex, ""), outlineWidth: number(style.outlineWidth, 0...20, usual.outlineWidth),
            shadowDepth: number(style.shadowDepth, 0...20, usual.shadowDepth), glowSize: number(style.glowSize, 0...30, 0), animation: safe(style.animation)
        )
    }

    /// The parts of an animation put their numbers into range as they are read. Their colors end up in tags, so only colors stay.
    private static func safe(_ animation: KaraokeAnimation) -> KaraokeAnimation {
        func color(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) == nil ? "" : hex }
        var copy = animation
        if var layer = copy.particles {
            (layer.primaryHex, layer.accentHex) = (color(layer.primaryHex), color(layer.accentHex))
            copy.particles = layer
        }
        if var layer = copy.backdrop {
            (layer.primaryHex, layer.accentHex) = (color(layer.primaryHex), color(layer.accentHex))
            copy.backdrop = layer
        }
        if var line = copy.choreography?.transition {
            // Reassign through the clamping setters used for decoding and live edits.
            if let entry = line.packEntryTransition { line.packEntryTransition = entry }
            if let exit = line.packExitTransition { line.packExitTransition = exit }
            if let handoff = line.packHandoff { line.packHandoff = handoff }
            copy.choreography?.transition = line
        }
        if var guide = copy.guideMotion {
            guide.packMovement = guide.packMovement?.clamped()
            guide.packTrail = guide.packTrail?.clamped()
            guide.trackColorHex = color(guide.trackColorHex)
            guide.impact.accentHex = color(guide.impact.accentHex)
            copy.guideMotion = guide
        }
        copy.scene = copy.scene?.safe
        copy.packSungFX = KaraokePackSungFX.clamped(copy.packSungFX)
        copy.sungFX = copy.sungFX.map(\.safe)
        if !copy.foodAnimalFX.isEmpty {
            copy.foodAnimalFX = copy.foodAnimalFX.map { fx in
                KaraokeFoodAnimalFX(fx.kind, intensity: fx.intensity, density: fx.density, primaryHex: color(fx.primaryHex), accentHex: color(fx.accentHex))
            }
        }
        if !copy.thematicFX.isEmpty {
            copy.thematicFX = copy.thematicFX.compactMap { fx in
                guard fx.kind.isActive else { return nil }
                return KaraokeThematicFX(fx.kind, intensity: fx.intensity, density: fx.density, primaryHex: color(fx.primaryHex), accentHex: color(fx.accentHex))
            }
        }
        return copy
    }

    /// Only code and templates: no lyrics, no finished rows, no names and no times.
    static func templates(_ rows: [KaraokeScriptEvent]) -> [KaraokeScriptEvent] {
        var room = maxTemplateBytes, kept: [KaraokeScriptEvent] = []
        for row in rows.prefix(maxTemplateRows) where row.isTemplate {
            room -= row.text.utf8.count
            guard room >= 0 else { break }
            var row = row
            (row.startMs, row.endMs, row.actor) = (0, 0, "")
            kept.append(row)
        }
        return kept
    }
}
