import CryptoKit
import Foundation

// MARK: - Manifest

/// Identifies the source media of a `.zgmfx` episode without storing its path.
public struct ZGMFXMediaFingerprint: Codable, Hashable, Sendable {
    public static let partialHashChunkBytes = 1 << 20

    public var filename: String
    public var durationMs: Int
    public var byteSize: Int64
    /// SHA-256 over the size plus the first and last 1 MiB. Empty when unknown.
    public var partialHash: String

    public init(filename: String, durationMs: Int, byteSize: Int64, partialHash: String = "") {
        self.filename = filename
        self.durationMs = durationMs
        self.byteSize = byteSize
        self.partialHash = partialHash
    }

    /// Reads only the head and tail of `fileURL`; source media is never modified.
    public static func make(fileURL: URL, durationMs: Int) throws -> ZGMFXMediaFingerprint {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var hasher = SHA256()
        withUnsafeBytes(of: size.littleEndian) { hasher.update(bufferPointer: $0) }
        try handle.seek(toOffset: 0)
        hasher.update(data: try handle.read(upToCount: partialHashChunkBytes) ?? Data())
        if size > UInt64(partialHashChunkBytes) {
            try handle.seek(toOffset: max(UInt64(partialHashChunkBytes), size - UInt64(partialHashChunkBytes)))
            hasher.update(data: try handle.read(upToCount: partialHashChunkBytes) ?? Data())
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return ZGMFXMediaFingerprint(
            filename: fileURL.lastPathComponent,
            durationMs: durationMs,
            byteSize: Int64(size),
            partialHash: hash
        )
    }

    /// Hash + size when both sides have a hash (survives renames); otherwise filename + size + duration.
    public func matches(_ other: ZGMFXMediaFingerprint) -> Bool {
        guard byteSize == other.byteSize else { return false }
        if !partialHash.isEmpty, !other.partialHash.isEmpty {
            return partialHash == other.partialHash
        }
        return filename.caseInsensitiveCompare(other.filename) == .orderedSame
            && abs(durationMs - other.durationMs) <= 50
    }
}

public struct ZGMFXManifest: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var episodeID: UUID
    public var showID: UUID?
    public var createdAt: Date
    public var updatedAt: Date
    public var sourceMediaFingerprint: ZGMFXMediaFingerprint?
    public var appVersion: String

    public init(
        schemaVersion: Int = ZGMFXManifest.currentSchemaVersion,
        episodeID: UUID,
        showID: UUID?,
        createdAt: Date,
        updatedAt: Date,
        sourceMediaFingerprint: ZGMFXMediaFingerprint?,
        appVersion: String
    ) {
        self.schemaVersion = schemaVersion
        self.episodeID = episodeID
        self.showID = showID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sourceMediaFingerprint = sourceMediaFingerprint
        self.appVersion = appVersion
    }
}

// MARK: - Payloads

/// `preset.json`: the Show Preset snapshot, including Glossary entries and `customHonorifics`.
public struct ZGMFXPreset: Codable, Equatable, Sendable {
    public var name: String
    public var honorificsPolicy: HonorificsPolicy
    public var snapshot: ShowPresetSnapshot
    public var characterVoiceNotes: [String: String]

    public var glossaryEntries: [ShowGlossaryEntry] { snapshot.glossaryEntries }
    public var customHonorifics: [CustomHonorificRule] { snapshot.customHonorifics }
    /// 12-14a show typography; nil for bundles written before 12-14a or presets on the built-in styles.
    public var assStyleProfile: ShowPresetASSStyleProfile? { snapshot.assStyleProfile }
    /// 12-14b unified Character Sheet, relationships, and confirmed WavLM voice bank.
    public var characterSheet: ShowCharacterSheet? { snapshot.characterSheet }
    /// 12-15b-1 export-only `[Script Info]` staff credits.
    public var staffCredits: ShowStaffCredits? { snapshot.staffCredits }
    /// 12-15b-1 export-only filename template pattern.
    public var exportFilenameTemplate: String? { snapshot.exportFilenameTemplate }
    /// 12-20a-2 per-show local Season Translation Memory.
    public var translationMemory: SeasonTranslationMemory? { snapshot.translationMemory }
    /// 12-20a-2 per-show scoped OCR Correction Memory.
    public var ocrCorrectionMemory: OCRCorrectionMemory? { snapshot.ocrCorrectionMemory }
    /// 17d marked OP and ED ranges.
    public var seasonSongMarks: SeasonSongMarks? { snapshot.seasonSongMarks }
    /// 19e-2 texts that new episodes ignore.
    public var showNoise: ShowNoiseRules? { snapshot.showNoise }
    /// 18e openings, endings and saved song lines.
    public var series: ShowSeries? { snapshot.series }

    /// The typography an import adopts: the bundle's profile when `payload` carries typography
    /// (Same Episode and Season Carryover both do). Nil leaves the local preset's styles untouched.
    public func assStyleProfile(applying payload: ZGMFXPayload) -> ShowPresetASSStyleProfile? {
        payload.contains(.assStyleProfile) ? snapshot.assStyleProfile : nil
    }

    /// The staff credits an import adopts for Same Episode or Season Carryover payloads.
    public func staffCredits(applying payload: ZGMFXPayload) -> ShowStaffCredits? {
        guard payload.contains(.exportMetadata), let credits = snapshot.staffCredits, !credits.isEmpty else {
            return nil
        }
        return credits
    }

    /// The filename template an import adopts for Same Episode or Season Carryover payloads.
    public func exportFilenameTemplate(applying payload: ZGMFXPayload) -> String? {
        guard payload.contains(.exportMetadata),
              let pattern = snapshot.exportFilenameTemplate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pattern.isEmpty
        else { return nil }
        return pattern
    }

    /// Unified Character Sheet lifting legacy `characterVoiceNotes` seamlessly when reading pre-12-14b bundles.
    public var effectiveCharacterSheet: ShowCharacterSheet {
        ShowCharacterSheet.migratingLegacyVoiceNotes(characterVoiceNotes, into: snapshot.characterSheet)
    }

    /// The Character Sheet an import adopts for Same Episode or Season Carryover payloads.
    public func characterSheet(applying payload: ZGMFXPayload) -> ShowCharacterSheet? {
        guard payload.contains(.characterSheet) else { return nil }
        let resolved = effectiveCharacterSheet
        return resolved.isEmpty ? nil : resolved
    }

    /// The Season Translation Memory an import adopts for Same Episode or Season Carryover payloads.
    public func translationMemory(applying payload: ZGMFXPayload) -> SeasonTranslationMemory? {
        guard payload.contains(.seasonMemory), let tm = snapshot.translationMemory, !tm.isEmpty else { return nil }
        return tm
    }

    /// The Scoped OCR Correction Memory an import adopts for Same Episode or Season Carryover payloads.
    public func ocrCorrectionMemory(applying payload: ZGMFXPayload) -> OCRCorrectionMemory? {
        guard payload.contains(.seasonMemory), let ocr = snapshot.ocrCorrectionMemory, !ocr.isEmpty else { return nil }
        return ocr
    }

    /// The marked OP and ED ranges an import adopts for Same Episode or Season Carryover payloads.
    public func seasonSongMarks(applying payload: ZGMFXPayload) -> SeasonSongMarks? {
        guard payload.contains(.seasonMemory), let songs = snapshot.seasonSongMarks, !songs.isEmpty else { return nil }
        return songs
    }

    /// The openings, endings and saved song lines an import adopts for Same Episode or Season Carryover payloads.
    public func series(applying payload: ZGMFXPayload) -> ShowSeries? {
        payload.contains(.seasonMemory) ? snapshot.series : nil
    }

    public init(
        name: String,
        honorificsPolicy: HonorificsPolicy,
        snapshot: ShowPresetSnapshot,
        characterVoiceNotes: [String: String] = [:]
    ) {
        self.name = name
        self.honorificsPolicy = honorificsPolicy
        self.snapshot = snapshot
        self.characterVoiceNotes = characterVoiceNotes
    }
}

/// One canonical episode cue with its review state and speaker attribution.
public struct ZGMFXCue: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: String
    public var text: String
    public var secondaryText: String
    public var speakerLabel: String
    public var isItalic: Bool
    public var isDualSpeaker: Bool
    public var isNoise: Bool
    public var isTypeset: Bool
    public var typesetCategory: String
    public var flagReasons: [String]
    public var isVerified: Bool
    public var isBookmarked: Bool
    public var userApprovedText: Bool
    public var userApprovedTiming: Bool
    /// 18b: nil unless the cue is tagged as a sign, so bundles without signs look as they did before.
    public var isSign: Bool?
    public var signComment: String?
    /// 18d: nil unless the cue has an opening, ending or karaoke tag.
    public var song: SongTag?
    /// 18o: nil unless the times of the cue were set on frames.
    public var frameTiming: FrameTiming?
    /// 19d: nil unless the syllables of the cue were timed. A file from before has none.
    public var karaoke: CueKaraoke?

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: String = "bottom",
        text: String,
        secondaryText: String = "",
        speakerLabel: String = "",
        isItalic: Bool = false,
        isDualSpeaker: Bool = false,
        isNoise: Bool = false,
        isTypeset: Bool = false,
        typesetCategory: String = "",
        flagReasons: [String] = [],
        isVerified: Bool = false,
        isBookmarked: Bool = false,
        userApprovedText: Bool = false,
        userApprovedTiming: Bool = false,
        isSign: Bool = false,
        signComment: String = "",
        song: SongTag = SongTag(),
        frameTiming: FrameTiming? = nil,
        karaoke: CueKaraoke? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.text = text
        self.secondaryText = secondaryText
        self.speakerLabel = speakerLabel
        self.isItalic = isItalic
        self.isDualSpeaker = isDualSpeaker
        self.isNoise = isNoise
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.flagReasons = flagReasons
        self.isVerified = isVerified
        self.isBookmarked = isBookmarked
        self.userApprovedText = userApprovedText
        self.userApprovedTiming = userApprovedTiming
        self.isSign = isSign ? true : nil
        self.signComment = isSign && !signComment.isEmpty ? signComment : nil
        self.song = song.isEmpty ? nil : song
        self.frameTiming = frameTiming
        self.karaoke = karaoke
    }
}

/// `cues.json`: canonical episode cues and chapters.
public struct ZGMFXCueSheet: Codable, Equatable, Sendable {
    public var cues: [ZGMFXCue]
    public var chapters: [MediaChapter]

    public init(cues: [ZGMFXCue] = [], chapters: [MediaChapter] = []) {
        self.cues = cues
        self.chapters = chapters
    }
}

/// `state/karaoke.json`: everything the Karaoke page needs to restore after relaunch.
public struct ZGMFXKaraokeState: Codable, Equatable, Sendable {
    public var rawLyrics: String
    public var rawTranslation: String
    public var requestedCutMode: KaraokeCutMode
    public var songStartMs: Int
    public var songEndMs: Int
    /// Layout, `\k`/`\kf` tag style, fonts and colors.
    public var renderConfig: KaraokeRenderConfig
    public var document: KaraokeDocument?
    /// 19d-3a: songs of imported scripts and songs with an effect of the app. Nil without any, so older projects stay as they were.
    public var importedBlocks: [ImportedKaraokeBlock]?
    /// 19k: the beats of the song in `document`. Nil until someone looks for them.
    public var beatGrid: KaraokeBeatGrid?
    /// 20n-QA5 (S-161): persisted link between imported lyric rows and episode cues. Nil when lyrics were not imported from cues.
    public var cueLinks: [KaraokeCueLink]?
    /// The top-level song mirrors the selection for older readers. Both fields are absent for a default OP.
    public var tracks: [KaraokeSongTrack]?
    public var activeTrackID: UUID?

    public init(
        rawLyrics: String,
        rawTranslation: String = "",
        requestedCutMode: KaraokeCutMode = .auto,
        songStartMs: Int,
        songEndMs: Int,
        renderConfig: KaraokeRenderConfig = KaraokeRenderConfig(),
        document: KaraokeDocument? = nil,
        importedBlocks: [ImportedKaraokeBlock]? = nil,
        beatGrid: KaraokeBeatGrid? = nil,
        cueLinks: [KaraokeCueLink]? = nil,
        tracks: [KaraokeSongTrack]? = nil, activeTrackID: UUID? = nil
    ) {
        self.beatGrid = beatGrid
        self.rawLyrics = rawLyrics
        self.rawTranslation = rawTranslation
        self.requestedCutMode = requestedCutMode
        self.songStartMs = songStartMs
        self.songEndMs = songEndMs
        self.renderConfig = renderConfig
        self.document = document
        self.importedBlocks = importedBlocks
        self.cueLinks = cueLinks
        self.tracks = tracks
        self.activeTrackID = activeTrackID
    }
}

/// A file under `templates/`, such as an OP/ED `.ass` template or style sheet.
public struct ZGMFXTemplateFile: Hashable, Sendable {
    public static let allowedExtensions: Set<String> = ["ass", "ssa", "json"]

    public var filename: String
    public var contents: Data

    public init(filename: String, contents: Data) {
        self.filename = filename
        self.contents = contents
    }
}

// MARK: - Bundle

/// One-episode `.zgmfx` directory bundle:
/// `manifest.json`, `preset.json`, `cues.json`, `state/karaoke.json`, `templates/`, `signatures/`.
public struct ZGMFXBundle: Equatable, Sendable {
    public static let pathExtension = "zgmfx"
    public static let maxFileBytes = 64 * 1024 * 1024
    public static let maxDirectoryEntries = 64

    public var manifest: ZGMFXManifest
    public var preset: ZGMFXPreset?
    public var cueSheet: ZGMFXCueSheet
    public var karaoke: ZGMFXKaraokeState?
    public var templates: [ZGMFXTemplateFile]
    public var signatures: [AcousticThemeSignature]

    public init(
        manifest: ZGMFXManifest,
        preset: ZGMFXPreset? = nil,
        cueSheet: ZGMFXCueSheet = ZGMFXCueSheet(),
        karaoke: ZGMFXKaraokeState? = nil,
        templates: [ZGMFXTemplateFile] = [],
        signatures: [AcousticThemeSignature] = []
    ) {
        self.manifest = manifest
        self.preset = preset
        self.cueSheet = cueSheet
        self.karaoke = karaoke
        self.templates = templates
        self.signatures = signatures
    }

    public enum BundleError: Error, Equatable, Sendable {
        case invalidDestination
        case destinationNotBundle
        case notABundle
        case missingManifest
        case unsupportedSchema(Int)
        case unsafePath(String)
        case duplicateFilename(String)
        case oversized(String)
        case tooManyEntries(String)
    }

    enum Layout {
        static let manifest = "manifest.json"
        static let preset = "preset.json"
        static let cues = "cues.json"
        static let stateDirectory = "state"
        static let karaoke = "karaoke.json"
        static let templatesDirectory = "templates"
        static let signaturesDirectory = "signatures"
    }

    // MARK: Write

    /// Stages the whole bundle in a temporary directory on the destination volume, then swaps it in.
    /// Refuses any destination that is not a `.zgmfx` directory bundle so source media is never overwritten.
    public func write(to destination: URL) throws {
        let fm = FileManager.default
        guard destination.isFileURL, destination.pathExtension.lowercased() == Self.pathExtension else {
            throw BundleError.invalidDestination
        }
        if fm.fileExists(atPath: destination.path) {
            try Self.requireBundleDirectory(destination)
        }

        var files: [(path: [String], data: Data)] = [
            ([Layout.manifest], try Self.encode(manifest)),
            ([Layout.cues], try Self.encode(cueSheet)),
        ]
        if let preset { files.append(([Layout.preset], try Self.encode(preset))) }
        if let karaoke { files.append(([Layout.stateDirectory, Layout.karaoke], try Self.encode(karaoke))) }
        try Self.checkEntryCount(templates.count, Layout.templatesDirectory)
        for template in templates {
            try Self.validateFilename(template.filename, allowedExtensions: ZGMFXTemplateFile.allowedExtensions)
            files.append(([Layout.templatesDirectory, template.filename], template.contents))
        }
        try Self.checkEntryCount(signatures.count, Layout.signaturesDirectory)
        for (offset, signature) in signatures.enumerated() {
            files.append(([Layout.signaturesDirectory, Self.signatureFilename(signature, at: offset)], try Self.encode(signature)))
        }
        var seen = Set<String>()
        for file in files {
            let key = file.path.joined(separator: "/").lowercased()
            guard seen.insert(key).inserted else { throw BundleError.duplicateFilename(key) }
            guard file.data.count <= Self.maxFileBytes else { throw BundleError.oversized(key) }
        }
        try Task.checkCancellation()

        let staging = try fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destination.deletingLastPathComponent(),
            create: true
        )
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: staged, withIntermediateDirectories: false)
        for file in files {
            var url = staged
            for component in file.path.dropLast() {
                url.appendPathComponent(component, isDirectory: true)
            }
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try file.data.write(to: url.appendingPathComponent(file.path[file.path.count - 1]), options: .withoutOverwriting)
        }
        try Task.checkCancellation()

        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: destination)
        }
    }

    // MARK: Read

    public static func read(from root: URL) throws -> ZGMFXBundle {
        try requireBundleDirectory(root)
        let root = root.standardizedFileURL.resolvingSymlinksInPath()

        guard let manifestData = try readFile(root, [Layout.manifest]) else { throw BundleError.missingManifest }
        let manifest = try decode(ZGMFXManifest.self, from: manifestData)
        guard (1...ZGMFXManifest.currentSchemaVersion).contains(manifest.schemaVersion) else {
            throw BundleError.unsupportedSchema(manifest.schemaVersion)
        }
        let preset = try readFile(root, [Layout.preset]).map { try decode(ZGMFXPreset.self, from: $0) }
        let cueSheet = try readFile(root, [Layout.cues]).map { try decode(ZGMFXCueSheet.self, from: $0) } ?? ZGMFXCueSheet()
        let karaoke = try readFile(root, [Layout.stateDirectory, Layout.karaoke])
            .map { try decode(ZGMFXKaraokeState.self, from: $0) }
        try Task.checkCancellation()

        let templates = try directoryFiles(root, Layout.templatesDirectory).map { name in
            try validateFilename(name, allowedExtensions: ZGMFXTemplateFile.allowedExtensions)
            return ZGMFXTemplateFile(filename: name, contents: try readFile(root, [Layout.templatesDirectory, name]) ?? Data())
        }
        let signatures = try directoryFiles(root, Layout.signaturesDirectory).map { name in
            try validateFilename(name, allowedExtensions: ["json"])
            let data = try readFile(root, [Layout.signaturesDirectory, name]) ?? Data()
            return try decode(AcousticThemeSignature.self, from: data)
        }
        return ZGMFXBundle(
            manifest: manifest,
            preset: preset,
            cueSheet: cueSheet,
            karaoke: karaoke,
            templates: templates,
            signatures: signatures
        )
    }

    // MARK: Path Guards

    /// A single, visible path component with an allowed extension: no separators, `..`, or control characters.
    static func validateFilename(_ name: String, allowedExtensions: Set<String>) throws {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        guard !name.isEmpty,
              name.utf8.count <= 255,
              !name.hasPrefix("."),
              !name.contains(".."),
              name.rangeOfCharacter(from: forbidden) == nil,
              name.trimmingCharacters(in: .whitespaces) == name,
              allowedExtensions.contains((name as NSString).pathExtension.lowercased())
        else { throw BundleError.unsafePath(name) }
    }

    private static func requireBundleDirectory(_ url: URL) throws {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard url.isFileURL, values?.isSymbolicLink == false, values?.isDirectory == true else {
            throw BundleError.notABundle
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: url.path)
        guard contents.isEmpty || contents.contains(Layout.manifest) else { throw BundleError.destinationNotBundle }
    }

    /// Reads a regular, non-symlinked file that must resolve inside `root`. Returns nil when absent.
    private static func readFile(_ root: URL, _ components: [String]) throws -> Data? {
        var url = root
        for component in components {
            url.appendPathComponent(component)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink == false else { throw BundleError.unsafePath(components.joined(separator: "/")) }
        }
        let relative = components.joined(separator: "/")
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard resolved.hasPrefix(root.path + "/") else { throw BundleError.unsafePath(relative) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw BundleError.unsafePath(relative) }
        guard (values.fileSize ?? 0) <= maxFileBytes else { throw BundleError.oversized(relative) }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Sorted, non-hidden entry names in an optional bundle subdirectory.
    private static func directoryFiles(_ root: URL, _ directory: String) throws -> [String] {
        let url = root.appendingPathComponent(directory, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard values.isSymbolicLink == false, values.isDirectory == true else { throw BundleError.unsafePath(directory) }
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { !$0.hasPrefix(".") }
            .sorted()
        try checkEntryCount(names.count, directory)
        return names
    }

    private static func checkEntryCount(_ count: Int, _ directory: String) throws {
        guard count <= maxDirectoryEntries else { throw BundleError.tooManyEntries(directory) }
    }

    private static func signatureFilename(_ signature: AcousticThemeSignature, at offset: Int) -> String {
        let label = String(signature.label.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.prefix(32))
        return String(format: "%02d", offset + 1) + (label.isEmpty ? "" : "-\(label)") + ".json"
    }

    // MARK: Coding

    private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(dateStyle))
        }
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? dateStyle.parse(text) { return date }
            return try Date.ISO8601FormatStyle().parse(text)
        }
        return try decoder.decode(type, from: data)
    }
}

// MARK: - Sync Mode Auto-Detection

/// Bundle parts an import applies.
public struct ZGMFXPayload: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let cues = ZGMFXPayload(rawValue: 1 << 0)
    public static let karaoke = ZGMFXPayload(rawValue: 1 << 1)
    public static let preset = ZGMFXPayload(rawValue: 1 << 2)
    public static let glossary = ZGMFXPayload(rawValue: 1 << 3)
    public static let customHonorifics = ZGMFXPayload(rawValue: 1 << 4)
    public static let templates = ZGMFXPayload(rawValue: 1 << 5)
    public static let signatures = ZGMFXPayload(rawValue: 1 << 6)
    /// 12-14a per-show ASS typography (`ShowPresetSnapshot.assStyleProfile`).
    public static let assStyleProfile = ZGMFXPayload(rawValue: 1 << 7)
    /// 12-14b unified Character Sheet, relationships, and confirmed WavLM Voice Bank.
    public static let characterSheet = ZGMFXPayload(rawValue: 1 << 8)
    /// 12-15b-1 export-only `[Script Info]` staff credits and filename template.
    public static let exportMetadata = ZGMFXPayload(rawValue: 1 << 9)
    /// 12-20a-2 Season Translation Memory and Scoped OCR Correction Memory.
    public static let seasonMemory = ZGMFXPayload(rawValue: 1 << 10)

    /// Show-level knowledge that never overwrites episode cues.
    public static let seasonCarryover: ZGMFXPayload = [
        .glossary, .customHonorifics, .templates, .signatures, .assStyleProfile, .characterSheet, .exportMetadata, .seasonMemory,
    ]
    public static let all: ZGMFXPayload = [.cues, .karaoke, .preset, .seasonCarryover]
}

public enum ZGMFXSyncMode: String, Codable, CaseIterable, Sendable {
    /// Same episode: cues, karaoke, preset, glossary and templates.
    case sameEpisodeFullImport
    /// Same show, different episode media: glossary, custom honorifics, OP/ED templates, theme signatures
    /// and ASS typography.
    case seasonCarryover
    case incompatible

    public var payload: ZGMFXPayload {
        switch self {
        case .sameEpisodeFullImport: .all
        case .seasonCarryover: .seasonCarryover
        case .incompatible: []
        }
    }
}

/// The active job/episode an incoming bundle is compared against.
public struct ZGMFXSyncTarget: Hashable, Sendable {
    public var episodeID: UUID?
    public var showID: UUID?
    public var sourceMediaFingerprint: ZGMFXMediaFingerprint?

    public init(episodeID: UUID? = nil, showID: UUID? = nil, sourceMediaFingerprint: ZGMFXMediaFingerprint? = nil) {
        self.episodeID = episodeID
        self.showID = showID
        self.sourceMediaFingerprint = sourceMediaFingerprint
    }
}

public enum ZGMFXSyncDetector {
    /// Episode ID or media match → full import. Same show (or a target with no show yet) → season carryover.
    /// An unsupported schema or a different show → incompatible.
    public static func detect(manifest: ZGMFXManifest, target: ZGMFXSyncTarget) -> ZGMFXSyncMode {
        guard (1...ZGMFXManifest.currentSchemaVersion).contains(manifest.schemaVersion) else { return .incompatible }
        if target.episodeID == manifest.episodeID {
            return .sameEpisodeFullImport
        }
        if let incoming = manifest.sourceMediaFingerprint,
           let active = target.sourceMediaFingerprint,
           incoming.matches(active)
        {
            return .sameEpisodeFullImport
        }
        guard manifest.showID != nil else { return .incompatible }
        if target.showID == nil || target.showID == manifest.showID {
            return .seasonCarryover
        }
        return .incompatible
    }
}
