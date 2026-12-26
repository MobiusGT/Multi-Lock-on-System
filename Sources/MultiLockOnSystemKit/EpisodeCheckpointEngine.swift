import Darwin
import Foundation

// MARK: - 12-19a Named Episode Checkpoints

/// Where a checkpoint's cues came from.
public enum CheckpointSourceKind: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case extractionJob
    case subCompareSession

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .extractionJob: "Extraction Job"
        case .subCompareSession: "Sub Compare Session"
        }
    }
}

/// One cue as it stood when a checkpoint was saved: text, timing, zone, flags and review state.
/// Extraction Jobs map `SubtitleCue`; Sub Compare sessions map the Master fields of `SubCompareRow`.
public struct CheckpointCueSnapshot: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var secondaryText: String?
    public var isItalic: Bool
    public var zone: ZoneKind
    public var isTypeset: Bool
    public var isNoise: Bool
    public var isVerified: Bool
    public var textApproved: Bool
    public var timingApproved: Bool
    public var speakerLabel: String?
    /// 19z: the MOSS `[Sxx]` that the label was given to, so a restored line can still be mapped anew. Empty without one, and
    /// nil when nobody knows, like in a checkpoint from before.
    public var rawSpeakerTag: String?
    /// Review provenance, kept so a rollback also restores which low-confidence `.ass` `Comment:` notes
    /// stay suppressed.
    public var textModified: Bool
    public var timingModified: Bool
    /// 18b: tagged as a sign, and the note that goes with the tag.
    public var isSign: Bool
    public var signComment: String?
    /// 18d: the opening, ending or karaoke tag. Nil without one.
    public var song: SongTag?
    /// 18o: the mark of times set on frames. Nil without one.
    public var frameTiming: FrameTiming?
    /// 19d: the timed syllables. Nil without any.
    public var karaoke: CueKaraoke?

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        secondaryText: String? = nil,
        isItalic: Bool = false,
        zone: ZoneKind = .bottom,
        isTypeset: Bool = false,
        isNoise: Bool = false,
        isVerified: Bool = false,
        textApproved: Bool = false,
        timingApproved: Bool = false,
        speakerLabel: String? = nil,
        rawSpeakerTag: String? = nil,
        textModified: Bool = false,
        timingModified: Bool = false,
        isSign: Bool = false,
        signComment: String? = nil,
        song: SongTag? = nil,
        frameTiming: FrameTiming? = nil,
        karaoke: CueKaraoke? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.secondaryText = Self.nonEmpty(secondaryText)
        self.isItalic = isItalic
        self.zone = zone
        self.isTypeset = isTypeset
        self.isNoise = isNoise
        self.isVerified = isVerified
        self.textApproved = textApproved
        self.timingApproved = timingApproved
        self.speakerLabel = Self.nonEmpty(speakerLabel)
        self.rawSpeakerTag = rawSpeakerTag
        self.textModified = textModified
        self.timingModified = timingModified
        self.isSign = isSign
        self.signComment = Self.nonEmpty(signComment)
        self.song = song?.isEmpty == false ? song : nil
        self.frameTiming = frameTiming
        self.karaoke = karaoke
    }

    private enum CodingKeys: String, CodingKey {
        case id, index, startMs, endMs, text, secondaryText, isItalic, zone, isTypeset, isNoise, isVerified
        case textApproved, timingApproved, speakerLabel, textModified, timingModified, isSign, signComment, song, frameTiming
        case karaoke, rawSpeakerTag
    }

    /// Tolerates checkpoints written by newer builds: unknown zones read as `.bottom`, missing flags as off.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            index: try c.decodeIfPresent(Int.self, forKey: .index) ?? 0,
            startMs: try c.decodeIfPresent(Int.self, forKey: .startMs) ?? 0,
            endMs: try c.decodeIfPresent(Int.self, forKey: .endMs) ?? 0,
            text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
            secondaryText: try c.decodeIfPresent(String.self, forKey: .secondaryText),
            isItalic: try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false,
            zone: ZoneKind(rawValue: try c.decodeIfPresent(String.self, forKey: .zone) ?? "") ?? .bottom,
            isTypeset: try c.decodeIfPresent(Bool.self, forKey: .isTypeset) ?? false,
            isNoise: try c.decodeIfPresent(Bool.self, forKey: .isNoise) ?? false,
            isVerified: try c.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false,
            textApproved: try c.decodeIfPresent(Bool.self, forKey: .textApproved) ?? false,
            timingApproved: try c.decodeIfPresent(Bool.self, forKey: .timingApproved) ?? false,
            speakerLabel: try c.decodeIfPresent(String.self, forKey: .speakerLabel),
            rawSpeakerTag: try c.decodeIfPresent(String.self, forKey: .rawSpeakerTag),
            textModified: try c.decodeIfPresent(Bool.self, forKey: .textModified) ?? false,
            timingModified: try c.decodeIfPresent(Bool.self, forKey: .timingModified) ?? false,
            isSign: try c.decodeIfPresent(Bool.self, forKey: .isSign) ?? false,
            signComment: try c.decodeIfPresent(String.self, forKey: .signComment),
            song: try? c.decodeIfPresent(SongTag.self, forKey: .song),
            frameTiming: try? c.decodeIfPresent(FrameTiming.self, forKey: .frameTiming),
            karaoke: try? c.decodeIfPresent(CueKaraoke.self, forKey: .karaoke)
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    // MARK: Facets

    /// Text, presentation and export flags: what a **Text Only** restore brings back.
    public func hasSameText(as other: Self) -> Bool {
        attributeChanges(from: other).isEmpty && text == other.text
    }

    public func hasSameTiming(as other: Self, toleranceMs: Int = 0) -> Bool {
        abs(startMs - other.startMs) <= toleranceMs && abs(endMs - other.endMs) <= toleranceMs
    }

    /// Every field except `index`, which is renumbered whenever cues are added or removed, and the mark of frame times, which
    /// changes nothing a person can see.
    public func hasSameState(as other: Self) -> Bool {
        var aligned = other
        aligned.index = index
        aligned.frameTiming = frameTiming
        return aligned == self
    }

    /// Non-wording parts of the text facet that differ from `baseline`.
    public func attributeChanges(from baseline: Self) -> [CheckpointAttributeChange] {
        var changes: [CheckpointAttributeChange] = []
        if (secondaryText ?? "") != (baseline.secondaryText ?? "") { changes.append(.secondaryText) }
        if isItalic != baseline.isItalic { changes.append(.italic) }
        if zone != baseline.zone { changes.append(.zone) }
        if isTypeset != baseline.isTypeset || isSign != baseline.isSign || signComment != baseline.signComment { changes.append(.typeset) }
        if song != baseline.song || karaoke != baseline.karaoke { changes.append(.song) }
        if isNoise != baseline.isNoise { changes.append(.noise) }
        return changes
    }

    /// This cue with `baseline`'s text facet: wording, secondary line, italic, zone, sign and noise
    /// flags, speaker, verification and text review state. Timing and identity are kept.
    public func restoringText(from baseline: Self) -> Self {
        var copy = self
        copy.text = baseline.text
        copy.secondaryText = baseline.secondaryText
        copy.isItalic = baseline.isItalic
        copy.zone = baseline.zone
        copy.isTypeset = baseline.isTypeset
        copy.isSign = baseline.isSign
        copy.signComment = baseline.signComment
        copy.song = baseline.song
        copy.karaoke = baseline.karaoke
        copy.isNoise = baseline.isNoise
        copy.isVerified = baseline.isVerified
        copy.textApproved = baseline.textApproved
        copy.textModified = baseline.textModified
        copy.speakerLabel = baseline.speakerLabel
        copy.rawSpeakerTag = baseline.rawSpeakerTag
        return copy
    }

    /// This cue with `baseline`'s start, end and timing review state. Text and identity are kept.
    public func restoringTiming(from baseline: Self) -> Self {
        var copy = self
        copy.startMs = baseline.startMs
        copy.endMs = baseline.endMs
        copy.frameTiming = baseline.frameTiming
        copy.timingApproved = baseline.timingApproved
        copy.timingModified = baseline.timingModified
        return copy
    }

    /// Clears fields the destination can't hold, so they never show up as unrestorable differences.
    /// Sub Compare Master rows have no secondary line, sign, song or noise flag.
    public func representable(in kind: CheckpointSourceKind) -> Self {
        guard kind == .subCompareSession else { return self }
        var copy = self
        copy.secondaryText = nil
        copy.isTypeset = false
        copy.isSign = false
        copy.signComment = nil
        copy.song = nil
        copy.karaoke = nil
        copy.frameTiming = nil
        copy.isNoise = false
        return copy
    }
}

/// A text-facet difference other than the wording itself, listed under the diff row.
public enum CheckpointAttributeChange: String, CaseIterable, Codable, Identifiable, Sendable {
    case secondaryText
    case italic
    case zone
    case typeset
    case song
    case noise

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .secondaryText: "Secondary Line"
        case .italic: "Italic"
        case .zone: "Zone"
        case .typeset: "Sign"
        case .song: "Song Tag"
        case .noise: "Noise"
        }
    }
}

// MARK: - Checkpoint

/// A named, local safety snapshot of one episode's cues and, optionally, its Show Preset typography.
/// Distinct from the Stage Cache and `.zgmfx` bundles: nothing reads a checkpoint except the
/// **Checkpoints & Diff** sheet, and nothing restores one without **Restore Selected**.
public struct EpisodeCheckpoint: Codable, Equatable, Identifiable, Sendable {
    public static let currentSchemaVersion = 1
    public static let maxNameLength = 120
    public static let maxNoteLength = 2_000

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var note: String
    /// Milliseconds since 1970, stored as an integer so JSON round trips are lossless.
    public var createdAtMs: Int64
    public var sourceKind: CheckpointSourceKind
    public var episodeTitle: String
    public var cues: [CheckpointCueSnapshot]
    /// `ShowPreset.assStyleProfile` when the checkpoint was saved; nil means the built-in styles.
    public var assStyleProfile: ShowPresetASSStyleProfile?
    /// 19d-3a: the songs with an effect of their own. Empty when the episode had none. Nil in checkpoints from before and in the ones of Sub
    /// Compare: nobody knows then.
    public var karaokeBlocks: [ImportedKaraokeBlock]?

    public init(
        id: UUID = UUID(),
        name: String,
        note: String = "",
        createdAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        sourceKind: CheckpointSourceKind,
        episodeTitle: String,
        cues: [CheckpointCueSnapshot],
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        karaokeBlocks: [ImportedKaraokeBlock]? = nil
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.name = name
        self.note = note
        self.createdAtMs = createdAtMs
        self.sourceKind = sourceKind
        self.episodeTitle = episodeTitle
        self.cues = cues
        self.assStyleProfile = assStyleProfile
        self.karaokeBlocks = karaokeBlocks
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, note, createdAtMs, sourceKind, episodeTitle, cues, assStyleProfile, karaokeBlocks
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0
        let rawKind = try c.decodeIfPresent(String.self, forKey: .sourceKind) ?? ""
        sourceKind = CheckpointSourceKind(rawValue: rawKind) ?? .extractionJob
        episodeTitle = try c.decodeIfPresent(String.self, forKey: .episodeTitle) ?? ""
        cues = try c.decodeIfPresent([CheckpointCueSnapshot].self, forKey: .cues) ?? []
        assStyleProfile = try c.decodeIfPresent(ShowPresetASSStyleProfile.self, forKey: .assStyleProfile)
        karaokeBlocks = try? c.decodeIfPresent([ImportedKaraokeBlock].self, forKey: .karaokeBlocks)
    }

    public var createdAt: Date { Date(timeIntervalSince1970: Double(createdAtMs) / 1_000) }

    public static func milliseconds(since1970 date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded())
    }

    /// `Checkpoint · HH:mm:ss` in 24-hour time.
    public static func defaultName(at date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "Checkpoint · %02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// One trimmed line of at most `maxNameLength` characters.
    public static func sanitizedName(_ raw: String) -> String {
        String(singleLine(raw).prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Trimmed, control characters removed (line breaks kept), at most `maxNoteLength` characters.
    public static func sanitizedNote(_ raw: String) -> String {
        let kept = raw.unicodeScalars.filter { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }
        return String(String(kept).trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNoteLength))
    }

    private static func singleLine(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let breaks = CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
            scalars.append(breaks ? " " : scalar)
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    public var summary: EpisodeCheckpointSummary {
        EpisodeCheckpointSummary(
            id: id, name: name, note: note, createdAtMs: createdAtMs, sourceKind: sourceKind,
            episodeTitle: episodeTitle, cueCount: cues.count, hasStyleProfile: assStyleProfile != nil
        )
    }
}

/// List entry for the checkpoint column: everything but the cues.
public struct EpisodeCheckpointSummary: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var note: String
    public var createdAtMs: Int64
    public var sourceKind: CheckpointSourceKind
    public var episodeTitle: String
    public var cueCount: Int
    public var hasStyleProfile: Bool

    public init(
        id: UUID,
        name: String,
        note: String,
        createdAtMs: Int64,
        sourceKind: CheckpointSourceKind,
        episodeTitle: String,
        cueCount: Int,
        hasStyleProfile: Bool
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.createdAtMs = createdAtMs
        self.sourceKind = sourceKind
        self.episodeTitle = episodeTitle
        self.cueCount = cueCount
        self.hasStyleProfile = hasStyleProfile
    }

    public var createdAt: Date { Date(timeIntervalSince1970: Double(createdAtMs) / 1_000) }
}

// MARK: - Atomic Local Store

public enum EpisodeCheckpointStoreError: Error, Equatable, LocalizedError, Sendable {
    case unsafeFilename(String)
    case unsafeDirectory
    case unsafeFile(String)
    case notFound(UUID)
    case emptyName
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .unsafeFilename(let name): "“\(name)” isn’t a safe checkpoint filename."
        case .unsafeDirectory: "The checkpoints folder isn’t a regular folder."
        case .unsafeFile(let name): "The checkpoint file “\(name)” isn’t a regular file."
        case .notFound: "This checkpoint no longer exists."
        case .emptyName: "Enter a name for the checkpoint."
        case .tooLarge: "This checkpoint is too large to save."
        }
    }
}

/// One `<uuid>.json` file per checkpoint inside a job's or Sub Compare session's `checkpoints/` folder.
/// Jobs and sessions share the Projects/<id>/ layout.
/// Writes are atomic and owner-only; symlinks, hard links and any filename other than `<UUID>.json`
/// are refused.
public struct EpisodeCheckpointStore: Equatable, Sendable {
    public static let folderName = "checkpoints"
    static let fileLimit = 64 * 1024 * 1024

    public let directory: URL
    private let project: ProjectStorageLayout.Project?

    public init(directory: URL) {
        self.directory = directory
        self.project = nil
    }

    init(project: ProjectStorageLayout.Project) {
        self.project = project
        self.directory = project.path(.checkpoints)
    }

    public static func forJob(_ jobUID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(jobUID).checkpoints
    }

    public static func forSubCompareSession(_ sessionID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(sessionID).checkpoints
    }

    // MARK: Filenames

    public static func filename(for id: UUID) -> String { "\(id.uuidString).json" }

    /// The checkpoint ID for a canonical `<UUID>.json` name; nil for anything else, including `..`, `/` and `\`.
    public static func checkpointID(fromFilename name: String) -> UUID? {
        guard name.hasSuffix(".json"), !name.contains("/"), !name.contains("\\"), !name.contains(".."),
              let id = UUID(uuidString: String(name.dropLast(5))), filename(for: id) == name
        else { return nil }
        return id
    }

    func fileURL(forFilename name: String) throws -> URL {
        _ = try project?.directory(for: .checkpoints)
        guard Self.checkpointID(fromFilename: name) != nil else { throw EpisodeCheckpointStoreError.unsafeFilename(name) }
        guard isSafeDirectory(allowMissing: true) else { throw EpisodeCheckpointStoreError.unsafeDirectory }
        guard let url = SafeFiles.child(directory, filename: name, extensions: ["json"]) else {
            throw EpisodeCheckpointStoreError.unsafeFilename(name)
        }
        return url
    }

    /// A real directory (never a symlink), or absent when `allowMissing`.
    func isSafeDirectory(allowMissing: Bool) -> Bool {
        guard let exists = try? ProjectStorageLayout.checkDirectory(directory) else { return false }
        return exists || allowMissing
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    // MARK: Save / Load / List / Rename / Delete

    /// Writes the checkpoint atomically (owner read/write only), replacing one with the same ID.
    public func save(_ checkpoint: EpisodeCheckpoint) throws {
        var stored = checkpoint
        stored.name = EpisodeCheckpoint.sanitizedName(checkpoint.name)
        stored.note = EpisodeCheckpoint.sanitizedNote(checkpoint.note)
        _ = try project?.directory(for: .checkpoints)
        guard !stored.name.isEmpty else { throw EpisodeCheckpointStoreError.emptyName }
        guard isSafeDirectory(allowMissing: true) else { throw EpisodeCheckpointStoreError.unsafeDirectory }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard isSafeDirectory(allowMissing: false) else { throw EpisodeCheckpointStoreError.unsafeDirectory }

        let name = Self.filename(for: stored.id)
        let url = try fileURL(forFilename: name)
        guard SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw EpisodeCheckpointStoreError.unsafeFile(name)
        }
        let data = try Self.encode(stored)
        guard data.count <= Self.fileLimit else { throw EpisodeCheckpointStoreError.tooLarge }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func load(id: UUID) throws -> EpisodeCheckpoint {
        try load(filename: Self.filename(for: id))
    }

    /// Loads `<UUID>.json`. The file must be a regular file whose content carries the same ID.
    public func load(filename: String) throws -> EpisodeCheckpoint {
        let url = try fileURL(forFilename: filename)
        guard let id = Self.checkpointID(fromFilename: filename) else {
            throw EpisodeCheckpointStoreError.unsafeFilename(filename)
        }
        guard Self.exists(url) else { throw EpisodeCheckpointStoreError.notFound(id) }
        guard SafeFiles.regular(url, limit: Self.fileLimit) else { throw EpisodeCheckpointStoreError.unsafeFile(filename) }
        let checkpoint = try JSONDecoder().decode(EpisodeCheckpoint.self, from: SafeFiles.read(url, limit: Self.fileLimit))
        guard checkpoint.id == id else { throw EpisodeCheckpointStoreError.unsafeFile(filename) }
        return checkpoint
    }

    /// Every readable checkpoint, newest first. Unsafe, foreign or unreadable entries are skipped.
    public func list() throws -> [EpisodeCheckpointSummary] {
        _ = try project?.directory(for: .checkpoints)
        guard isSafeDirectory(allowMissing: true) else { throw EpisodeCheckpointStoreError.unsafeDirectory }
        guard Self.exists(directory) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let decoder = JSONDecoder()
        var summaries: [EpisodeCheckpointSummary] = []
        for name in names {
            guard let id = Self.checkpointID(fromFilename: name),
                  let url = SafeFiles.child(directory, filename: name, extensions: ["json"]),
                  SafeFiles.regular(url, limit: Self.fileLimit),
                  let data = try? SafeFiles.read(url, limit: Self.fileLimit),
                  let header = try? decoder.decode(SummaryHeader.self, from: data),
                  header.id == id
            else { continue }
            summaries.append(header.summary)
        }
        return Self.newestFirst(summaries)
    }

    /// Renames a checkpoint and, when `note` is non-nil, replaces its note.
    @discardableResult
    public func rename(id: UUID, to name: String, note: String? = nil) throws -> EpisodeCheckpoint {
        let cleaned = EpisodeCheckpoint.sanitizedName(name)
        guard !cleaned.isEmpty else { throw EpisodeCheckpointStoreError.emptyName }
        var checkpoint = try load(id: id)
        checkpoint.name = cleaned
        if let note { checkpoint.note = note }
        try save(checkpoint)
        return checkpoint
    }

    public func delete(id: UUID) throws {
        try delete(filename: Self.filename(for: id))
    }

    /// Permanently removes `<UUID>.json`. A missing file is not an error; a symlink is refused.
    public func delete(filename: String) throws {
        let url = try fileURL(forFilename: filename)
        guard Self.exists(url) else { return }
        guard SafeFiles.regular(url, limit: Self.fileLimit) else { throw EpisodeCheckpointStoreError.unsafeFile(filename) }
        try FileManager.default.removeItem(at: url)
    }

    public static func newestFirst(_ summaries: [EpisodeCheckpointSummary]) -> [EpisodeCheckpointSummary] {
        summaries.sorted {
            if $0.createdAtMs != $1.createdAtMs { return $0.createdAtMs > $1.createdAtMs }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func encode(_ checkpoint: EpisodeCheckpoint) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(checkpoint)
    }

    /// Decodes everything a list row needs and counts cues without building them.
    private struct SummaryHeader: Decodable {
        private struct Skipped: Decodable {
            init(from decoder: any Decoder) throws {}
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, note, createdAtMs, sourceKind, episodeTitle, cues, assStyleProfile
        }

        let id: UUID
        let summary: EpisodeCheckpointSummary

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            let rawKind = try c.decodeIfPresent(String.self, forKey: .sourceKind) ?? ""
            summary = EpisodeCheckpointSummary(
                id: id,
                name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
                note: try c.decodeIfPresent(String.self, forKey: .note) ?? "",
                createdAtMs: try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0,
                sourceKind: CheckpointSourceKind(rawValue: rawKind) ?? .extractionJob,
                episodeTitle: try c.decodeIfPresent(String.self, forKey: .episodeTitle) ?? "",
                cueCount: try c.decodeIfPresent([Skipped].self, forKey: .cues)?.count ?? 0,
                hasStyleProfile: c.contains(.assStyleProfile) && (try? c.decodeNil(forKey: .assStyleProfile)) == false
            )
        }
    }
}

// MARK: - Visual Diff

public enum CheckpointCueDiffKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case unchanged
    case textChanged
    case timingChanged
    case textAndTimingChanged
    case addedInCurrent
    case removedFromCurrent

    public var id: String { rawValue }

    public var isChange: Bool { self != .unchanged }

    public var title: String {
        switch self {
        case .unchanged: "Unchanged"
        case .textChanged: "Text"
        case .timingChanged: "Timing"
        case .textAndTimingChanged: "Text & Timing"
        case .addedInCurrent: "Added"
        case .removedFromCurrent: "Removed"
        }
    }

    public var symbolName: String {
        switch self {
        case .unchanged: "equal.circle"
        case .textChanged: "character.cursor.ibeam"
        case .timingChanged: "timer"
        case .textAndTimingChanged: "arrow.triangle.2.circlepath"
        case .addedInCurrent: "plus.circle"
        case .removedFromCurrent: "minus.circle"
        }
    }

    /// Modes a row offers. Only rows where both text and timing differ get a choice.
    public var availableRestoreModes: [CheckpointRestoreMode] {
        switch self {
        case .textAndTimingChanged: [.both, .textOnly, .timingOnly]
        case .textChanged: [.textOnly]
        case .timingChanged: [.timingOnly]
        case .unchanged, .addedInCurrent, .removedFromCurrent: []
        }
    }
}

public enum CheckpointRestoreMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case both
    case textOnly
    case timingOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .both: "Text & Timing"
        case .textOnly: "Text Only"
        case .timingOnly: "Timing Only"
        }
    }

    var restoresText: Bool { self != .timingOnly }
    var restoresTiming: Bool { self != .textOnly }
}

/// How a baseline cue found its current counterpart.
public enum CheckpointMatchMethod: String, Codable, Sendable {
    /// Same cue UUID (checkpoints of this job or session, and `.zgmfx` bundles of the same episode).
    case identifier
    /// Overlapping time spans (bundles from another session or machine).
    case overlap
    /// Nearest start time within tolerance, preferring the same cue number.
    case nearest
}

/// One baseline ↔ current comparison row. Deltas read Snapshot → Current: `+120` means the current
/// cue starts 120 ms later than the snapshot.
public struct CheckpointCueDiff: Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: CheckpointCueDiffKind
    public var baseline: CheckpointCueSnapshot?
    public var current: CheckpointCueSnapshot?
    public var matchMethod: CheckpointMatchMethod?
    public var startDeltaMs: Int
    public var endDeltaMs: Int
    /// Snapshot → Current word and character spans (`removed` = snapshot only, `added` = current only).
    public var textSpans: [OCRDiffSpan]
    public var attributeChanges: [CheckpointAttributeChange]

    public init(
        id: String,
        kind: CheckpointCueDiffKind,
        baseline: CheckpointCueSnapshot?,
        current: CheckpointCueSnapshot?,
        matchMethod: CheckpointMatchMethod? = nil,
        startDeltaMs: Int = 0,
        endDeltaMs: Int = 0,
        textSpans: [OCRDiffSpan] = [],
        attributeChanges: [CheckpointAttributeChange] = []
    ) {
        self.id = id
        self.kind = kind
        self.baseline = baseline
        self.current = current
        self.matchMethod = matchMethod
        self.startDeltaMs = startDeltaMs
        self.endDeltaMs = endDeltaMs
        self.textSpans = textSpans
        self.attributeChanges = attributeChanges
    }

    public var startMs: Int { current?.startMs ?? baseline?.startMs ?? 0 }
    public var displayIndex: Int { current?.index ?? baseline?.index ?? 0 }
    public var availableRestoreModes: [CheckpointRestoreMode] { kind.availableRestoreModes }
}

public struct CheckpointDiffSummary: Equatable, Sendable {
    public var unchanged = 0
    public var textChanged = 0
    public var timingChanged = 0
    public var textAndTimingChanged = 0
    public var added = 0
    public var removed = 0

    public init() {}

    public var changed: Int { textChanged + timingChanged + textAndTimingChanged + added + removed }
    /// Rows whose text differs, including Text & Timing rows.
    public var textTotal: Int { textChanged + textAndTimingChanged }
    /// Rows whose timing differs, including Text & Timing rows.
    public var timingTotal: Int { timingChanged + textAndTimingChanged }

    mutating func count(_ kind: CheckpointCueDiffKind) {
        switch kind {
        case .unchanged: unchanged += 1
        case .textChanged: textChanged += 1
        case .timingChanged: timingChanged += 1
        case .textAndTimingChanged: textAndTimingChanged += 1
        case .addedInCurrent: added += 1
        case .removedFromCurrent: removed += 1
        }
    }
}

public struct CheckpointDiffOptions: Equatable, Sendable {
    /// Pair cues left over after UUID matching by time. Needed for `.zgmfx` bundles from another
    /// session or machine, and harmless for local checkpoints.
    public var matchByTime = true
    /// An overlap pairing needs at least this share of the shorter cue to overlap.
    public var minimumOverlapRatio = 0.5
    /// Cues that never overlap may still pair when their starts are this close.
    public var nearestStartToleranceMs = 750
    /// Start and end differences within this tolerance count as unchanged timing.
    public var timingToleranceMs = 0
    /// False when the baseline carries no typography (a `.zgmfx` bundle without a preset) or the
    /// current episode has no Show Preset to restore it into.
    public var compareStyleProfiles = true

    public init(
        matchByTime: Bool = true,
        minimumOverlapRatio: Double = 0.5,
        nearestStartToleranceMs: Int = 750,
        timingToleranceMs: Int = 0,
        compareStyleProfiles: Bool = true
    ) {
        self.matchByTime = matchByTime
        self.minimumOverlapRatio = minimumOverlapRatio
        self.nearestStartToleranceMs = nearestStartToleranceMs
        self.timingToleranceMs = timingToleranceMs
        self.compareStyleProfiles = compareStyleProfiles
    }
}

/// 19g: one Song Block that is not the same as in the snapshot. Its rows are not compared one by one: a song comes back as a whole.
public struct CheckpointSongChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case changed, added, removed }

    public var name: String
    public var kind: Kind

    public init(name: String, kind: Kind) { (self.name, self.kind) = (name, kind) }

    /// “OP changed”, read from the snapshot to the current episode.
    public var title: String {
        switch kind {
        case .changed: "\(name) changed"
        case .added: "\(name) was added"
        case .removed: "\(name) was removed"
        }
    }

    /// - Parameter baseline: Nil when the snapshot does not know its songs. Then nothing differs.
    /// - Returns: The changes in the order of the snapshot, then the new songs.
    static func between(_ baseline: [ImportedKaraokeBlock]?, _ current: [ImportedKaraokeBlock]) -> [Self] {
        guard let baseline, baseline != current else { return [] }
        var rest = current
        var changes: [Self] = []
        for song in baseline {
            // A song that was imported again is another one with the same name.
            guard let place = rest.firstIndex(where: { $0.id == song.id }) ?? rest.firstIndex(where: { $0.name == song.name }) else {
                changes.append(.init(name: song.name, kind: .removed))
                continue
            }
            if rest.remove(at: place) != song { changes.append(.init(name: song.name, kind: .changed)) }
        }
        return changes + rest.map { .init(name: $0.name, kind: .added) }
    }
}

public struct CheckpointDiffResult: Equatable, Sendable {
    /// Every row in time order, unchanged rows included.
    public var entries: [CheckpointCueDiff]
    public var summary: CheckpointDiffSummary
    public var styleProfileChanged: Bool
    public var songChanges: [CheckpointSongChange]

    public init(
        entries: [CheckpointCueDiff], summary: CheckpointDiffSummary, styleProfileChanged: Bool, songChanges: [CheckpointSongChange] = []
    ) {
        self.entries = entries
        self.summary = summary
        self.styleProfileChanged = styleProfileChanged
        self.songChanges = songChanges
    }

    public var changes: [CheckpointCueDiff] { entries.filter(\.kind.isChange) }
    public var hasDifferences: Bool { summary.changed > 0 || styleProfileChanged || !songChanges.isEmpty }
}

// MARK: - Selective Restore

/// A matched cue rewritten to `restored`, applied only while the live cue still equals `expected`.
public struct CheckpointCueUpdate: Equatable, Sendable {
    public var expected: CheckpointCueSnapshot
    public var restored: CheckpointCueSnapshot
    public var restoresText: Bool
    public var restoresTiming: Bool

    public init(expected: CheckpointCueSnapshot, restored: CheckpointCueSnapshot, restoresText: Bool, restoresTiming: Bool) {
        self.expected = expected
        self.restored = restored
        self.restoresText = restoresText
        self.restoresTiming = restoresTiming
    }

    public var id: UUID { expected.id }
}

/// Everything one **Restore Selected** changes. Hosts apply it as a single undo step.
public struct CheckpointRestorePlan: Equatable, Sendable {
    public var updates: [CheckpointCueUpdate]
    /// Snapshot cues missing from the current episode, recreated as saved.
    public var recreations: [CheckpointCueSnapshot]
    /// Cues added since the snapshot, removed only because their row was checked.
    public var removals: [CheckpointCueSnapshot]

    public init(
        updates: [CheckpointCueUpdate] = [],
        recreations: [CheckpointCueSnapshot] = [],
        removals: [CheckpointCueSnapshot] = []
    ) {
        self.updates = updates
        self.recreations = recreations
        self.removals = removals
    }

    public var isEmpty: Bool { updates.isEmpty && recreations.isEmpty && removals.isEmpty }
    public var cueCount: Int { updates.count + recreations.count + removals.count }
}

public enum CheckpointDiffEngine {
    // MARK: Diff

    /// Matches by exact UUID first, then (for leftovers) by overlapping time spans and nearest start.
    public static func diff(
        baseline: [CheckpointCueSnapshot],
        current: [CheckpointCueSnapshot],
        baselineStyleProfile: ShowPresetASSStyleProfile? = nil,
        currentStyleProfile: ShowPresetASSStyleProfile? = nil,
        baselineSongs: [ImportedKaraokeBlock]? = nil,
        currentSongs: [ImportedKaraokeBlock] = [],
        options: CheckpointDiffOptions = CheckpointDiffOptions()
    ) -> CheckpointDiffResult {
        var baselineUsed = Array(repeating: false, count: baseline.count)
        var currentUsed = Array(repeating: false, count: current.count)
        var pairs: [(baseline: Int, current: Int, method: CheckpointMatchMethod)] = []

        var baselineByID: [UUID: Int] = [:]
        for (offset, cue) in baseline.enumerated() where baselineByID[cue.id] == nil {
            baselineByID[cue.id] = offset
        }
        for (offset, cue) in current.enumerated() {
            guard let match = baselineByID[cue.id], !baselineUsed[match] else { continue }
            baselineUsed[match] = true
            currentUsed[offset] = true
            pairs.append((match, offset, .identifier))
        }

        if options.matchByTime {
            for pair in timePairs(baseline, current, baselineUsed: baselineUsed, currentUsed: currentUsed, options: options) {
                baselineUsed[pair.baseline] = true
                currentUsed[pair.current] = true
                pairs.append(pair)
            }
        }

        var entries: [CheckpointCueDiff] = []
        var ids = Set<String>()
        func uniqueID(_ raw: String) -> String {
            var candidate = raw
            var ordinal = 2
            while !ids.insert(candidate).inserted {
                candidate = "\(raw)#\(ordinal)"
                ordinal += 1
            }
            return candidate
        }

        for pair in pairs {
            let old = baseline[pair.baseline]
            let new = current[pair.current]
            let kind = classify(baseline: old, current: new, timingToleranceMs: options.timingToleranceMs)
            let textDiffers = old.text != new.text
            entries.append(CheckpointCueDiff(
                id: uniqueID("m-\(new.id.uuidString)"),
                kind: kind,
                baseline: old,
                current: new,
                matchMethod: pair.method,
                startDeltaMs: new.startMs - old.startMs,
                endDeltaMs: new.endMs - old.endMs,
                textSpans: textDiffers ? SubtitleCleanupEngine.computeInlineDiff(engineA: old.text, engineB: new.text) : [],
                attributeChanges: new.attributeChanges(from: old)
            ))
        }
        for (offset, cue) in current.enumerated() where !currentUsed[offset] {
            entries.append(CheckpointCueDiff(id: uniqueID("a-\(cue.id.uuidString)"), kind: .addedInCurrent, baseline: nil, current: cue))
        }
        for (offset, cue) in baseline.enumerated() where !baselineUsed[offset] {
            entries.append(CheckpointCueDiff(id: uniqueID("r-\(cue.id.uuidString)"), kind: .removedFromCurrent, baseline: cue, current: nil))
        }

        entries.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            let lhsRemoved = lhs.kind == .removedFromCurrent
            let rhsRemoved = rhs.kind == .removedFromCurrent
            if lhsRemoved != rhsRemoved { return !lhsRemoved }
            if lhs.displayIndex != rhs.displayIndex { return lhs.displayIndex < rhs.displayIndex }
            return lhs.id < rhs.id
        }

        var summary = CheckpointDiffSummary()
        for entry in entries { summary.count(entry.kind) }
        return CheckpointDiffResult(
            entries: entries,
            summary: summary,
            styleProfileChanged: options.compareStyleProfiles && baselineStyleProfile != currentStyleProfile,
            songChanges: CheckpointSongChange.between(baselineSongs, currentSongs)
        )
    }

    public static func classify(
        baseline: CheckpointCueSnapshot,
        current: CheckpointCueSnapshot,
        timingToleranceMs: Int = 0
    ) -> CheckpointCueDiffKind {
        let sameText = current.hasSameText(as: baseline)
        let sameTiming = current.hasSameTiming(as: baseline, toleranceMs: max(0, timingToleranceMs))
        switch (sameText, sameTiming) {
        case (true, true): return .unchanged
        case (false, true): return .textChanged
        case (true, false): return .timingChanged
        case (false, false): return .textAndTimingChanged
        }
    }

    /// Overlap pairs first (largest shared span, then closest start, then same cue number), then
    /// nearest-start pairs for cues that never overlap.
    private static func timePairs(
        _ baseline: [CheckpointCueSnapshot],
        _ current: [CheckpointCueSnapshot],
        baselineUsed: [Bool],
        currentUsed: [Bool],
        options: CheckpointDiffOptions
    ) -> [(baseline: Int, current: Int, method: CheckpointMatchMethod)] {
        let openBaseline = baseline.indices.filter { !baselineUsed[$0] }
        let openCurrent = current.indices.filter { !currentUsed[$0] }.sorted { current[$0].startMs < current[$1].startMs }
        guard !openBaseline.isEmpty, !openCurrent.isEmpty else { return [] }
        let starts = openCurrent.map { current[$0].startMs }
        let longest = openCurrent.map { current[$0].endMs - current[$0].startMs }.max() ?? 0
        let tolerance = max(0, options.nearestStartToleranceMs)

        struct Candidate {
            let baseline: Int
            let current: Int
            let overlapScore: Double
            let startGap: Int
            let sameIndex: Bool
        }
        var overlapCandidates: [Candidate] = []
        var nearestCandidates: [Candidate] = []
        for b in openBaseline {
            let old = baseline[b]
            var position = lowerBound(starts, old.startMs - longest - tolerance)
            while position < openCurrent.count, starts[position] <= max(old.endMs, old.startMs + tolerance) {
                let c = openCurrent[position]
                let new = current[c]
                position += 1
                let gap = abs(new.startMs - old.startMs)
                let shared = min(old.endMs, new.endMs) - max(old.startMs, new.startMs)
                let shorter = max(1, min(old.endMs - old.startMs, new.endMs - new.startMs))
                if shared > 0, Double(shared) / Double(shorter) >= options.minimumOverlapRatio {
                    let union = max(1, max(old.endMs, new.endMs) - min(old.startMs, new.startMs))
                    overlapCandidates.append(Candidate(
                        baseline: b, current: c, overlapScore: Double(shared) / Double(union),
                        startGap: gap, sameIndex: old.index == new.index
                    ))
                } else if gap <= tolerance {
                    nearestCandidates.append(Candidate(
                        baseline: b, current: c, overlapScore: 0, startGap: gap, sameIndex: old.index == new.index
                    ))
                }
            }
        }

        var takenBaseline = Set<Int>()
        var takenCurrent = Set<Int>()
        var pairs: [(baseline: Int, current: Int, method: CheckpointMatchMethod)] = []
        func take(_ candidates: [Candidate], method: CheckpointMatchMethod) {
            let ordered = candidates.sorted { lhs, rhs in
                if lhs.overlapScore != rhs.overlapScore { return lhs.overlapScore > rhs.overlapScore }
                if lhs.startGap != rhs.startGap { return lhs.startGap < rhs.startGap }
                if lhs.sameIndex != rhs.sameIndex { return lhs.sameIndex }
                if lhs.baseline != rhs.baseline { return lhs.baseline < rhs.baseline }
                return lhs.current < rhs.current
            }
            for candidate in ordered where !takenBaseline.contains(candidate.baseline) && !takenCurrent.contains(candidate.current) {
                takenBaseline.insert(candidate.baseline)
                takenCurrent.insert(candidate.current)
                pairs.append((candidate.baseline, candidate.current, method))
            }
        }
        take(overlapCandidates, method: .overlap)
        take(nearestCandidates, method: .nearest)
        return pairs
    }

    private static func lowerBound(_ sorted: [Int], _ value: Int) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    // MARK: Restore

    /// The mode a row can actually apply. Text-only rows restore text, timing-only rows restore
    /// timing, and a mode that would change nothing on the row (for example **Timing Only** on a
    /// text-only row) resolves to nil.
    public static func validatedMode(_ requested: CheckpointRestoreMode, for kind: CheckpointCueDiffKind) -> CheckpointRestoreMode? {
        switch kind {
        case .textAndTimingChanged: requested
        case .textChanged: requested.restoresText ? .textOnly : nil
        case .timingChanged: requested.restoresTiming ? .timingOnly : nil
        case .unchanged, .addedInCurrent, .removedFromCurrent: nil
        }
    }

    /// Turns checked rows into a restore plan. `selections` maps a checked row's ID to its mode;
    /// unchecked rows are absent. **Text Only** keeps current timing, **Timing Only** keeps current
    /// text, removed cues are recreated as saved, and added cues are removed only when checked.
    public static func resolve(
        _ entries: [CheckpointCueDiff],
        selections: [String: CheckpointRestoreMode]
    ) -> CheckpointRestorePlan {
        var plan = CheckpointRestorePlan()
        var recreated = Set<UUID>()
        var removed = Set<UUID>()
        var updated = Set<UUID>()
        for entry in entries {
            guard let requested = selections[entry.id] else { continue }
            switch entry.kind {
            case .unchanged:
                continue
            case .addedInCurrent:
                if let cue = entry.current, removed.insert(cue.id).inserted { plan.removals.append(cue) }
            case .removedFromCurrent:
                if let cue = entry.baseline, recreated.insert(cue.id).inserted { plan.recreations.append(cue) }
            case .textChanged, .timingChanged, .textAndTimingChanged:
                guard let old = entry.baseline, let new = entry.current,
                      let mode = validatedMode(requested, for: entry.kind) else { continue }
                var restored = new
                if mode.restoresText { restored = restored.restoringText(from: old) }
                if mode.restoresTiming { restored = restored.restoringTiming(from: old) }
                guard restored != new, updated.insert(new.id).inserted else { continue }
                plan.updates.append(CheckpointCueUpdate(
                    expected: new, restored: restored, restoresText: mode.restoresText, restoresTiming: mode.restoresTiming
                ))
            }
        }
        return plan
    }

    /// The reference result of applying `plan` to `current`: updates and removals only touch cues
    /// still in their previewed state, recreations are skipped when their ID exists, and cues are
    /// renumbered in start order the way Extraction Jobs reindex.
    public static func applying(_ plan: CheckpointRestorePlan, to current: [CheckpointCueSnapshot]) -> [CheckpointCueSnapshot] {
        let updates = Dictionary(plan.updates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let removals = Dictionary(plan.removals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [CheckpointCueSnapshot] = []
        for cue in current {
            if let removal = removals[cue.id], cue.hasSameState(as: removal) { continue }
            if let update = updates[cue.id], cue.hasSameState(as: update.expected) {
                var restored = update.restored
                restored.index = cue.index
                result.append(restored)
            } else {
                result.append(cue)
            }
        }
        var present = Set(result.map(\.id))
        for cue in plan.recreations where present.insert(cue.id).inserted {
            result.append(cue)
        }
        result.sort { $0.startMs != $1.startMs ? $0.startMs < $1.startMs : $0.index < $1.index }
        for offset in result.indices { result[offset].index = offset + 1 }
        return result
    }
}

// MARK: - `.zgmfx` Comparison Adapter

extension CheckpointCueSnapshot {
    /// A `.zgmfx` cue as a comparison baseline. Bundles carry no edit provenance, so both modified
    /// flags read as off.
    public init(zgmfx cue: ZGMFXCue) {
        self.init(
            id: cue.id,
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            text: cue.text,
            secondaryText: cue.secondaryText,
            isItalic: cue.isItalic,
            zone: ZoneKind(rawValue: cue.zone) ?? .bottom,
            isTypeset: cue.isTypeset,
            isNoise: cue.isNoise,
            isVerified: cue.isVerified,
            textApproved: cue.userApprovedText,
            timingApproved: cue.userApprovedTiming,
            speakerLabel: cue.speakerLabel
        )
    }
}

extension ZGMFXCue {
    /// The bundle cue for a checkpoint snapshot (no dual-speaker, sign category, flags or bookmark).
    public init(checkpoint cue: CheckpointCueSnapshot) {
        self.init(
            id: cue.id,
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            zone: cue.zone.rawValue,
            text: cue.text,
            secondaryText: cue.secondaryText ?? "",
            speakerLabel: cue.speakerLabel ?? "",
            isItalic: cue.isItalic,
            isNoise: cue.isNoise,
            isTypeset: cue.isTypeset,
            isVerified: cue.isVerified,
            userApprovedText: cue.textApproved,
            userApprovedTiming: cue.timingApproved
        )
    }
}

extension ZGMFXBundle {
    /// The bundle's cues as an in-memory comparison baseline, in cue order. The bundle is never modified.
    public var checkpointCues: [CheckpointCueSnapshot] {
        cueSheet.cues.map(CheckpointCueSnapshot.init(zgmfx:)).sorted {
            $0.index != $1.index ? $0.index < $1.index : $0.startMs < $1.startMs
        }
    }

    /// False when the bundle has no `preset.json`, so its typography is unknown rather than built-in.
    public var carriesTypography: Bool { preset != nil }

    /// The bundle's `ShowPreset.assStyleProfile`; nil for built-in styles or a bundle without a preset.
    public var checkpointStyleProfile: ShowPresetASSStyleProfile? { preset?.assStyleProfile }

    /// Nil when the bundle has no songs with an effect. An older bundle can leave them out, so that never means that there were none.
    public var checkpointSongs: [ImportedKaraokeBlock]? { karaoke?.importedBlocks }
}

// MARK: - 12-20a-1 v2 Patch Notes Formatter

/// Formats a `CheckpointDiffResult` into clean, shareable Markdown `v2` patch notes.
/// Pure Swift, deterministic, and safe for clipboard sharing or `.md` export.
public enum CheckpointPatchNotesFormatter: Sendable {
    public static func format(
        diff: CheckpointDiffResult,
        baselineLabel: String,
        episodeTitle: String
    ) -> String {
        let title = singleLine(episodeTitle).nilIfEmpty ?? "Episode"
        let baseline = singleLine(baselineLabel).nilIfEmpty ?? "Baseline"

        var lines: [String] = [
            "# v2 Patch Notes — \(title)",
            "",
            "Baseline: \(baseline)",
            "",
        ]

        guard diff.hasDifferences else {
            lines.append("No changes since \(baseline).")
            lines.append("")
            return lines.joined(separator: "\n")
        }

        lines.append("## Summary")
        lines.append("")
        lines.append("- **Text Revisions:** \(diff.summary.textTotal)")
        lines.append("- **Timing Adjustments:** \(diff.summary.timingTotal)")
        lines.append("- **Added Cues:** \(diff.summary.added)")
        lines.append("- **Removed Cues:** \(diff.summary.removed)")
        lines.append("- **ASS Typography Updated:** \(diff.styleProfileChanged ? "Yes" : "No")")
        if !diff.songChanges.isEmpty { lines.append("- **Song Blocks Updated:** \(diff.songChanges.count)") }

        let textEntries = diff.entries.filter { $0.kind == .textChanged || $0.kind == .textAndTimingChanged }
        if !textEntries.isEmpty {
            lines.append("")
            lines.append("## Text Revisions")
            lines.append("")
            lines.append("| Timestamp | Before | After | Details |")
            lines.append("| --- | --- | --- | --- |")
            for entry in textEntries {
                let timestamp = "`\(formatTimestamp(entry.startMs))`"
                let before = escapeMarkdownCell(clipped(entry.baseline?.text ?? "")).nilIfEmpty ?? "—"
                let after = escapeMarkdownCell(clipped(entry.current?.text ?? "")).nilIfEmpty ?? "—"
                var detailParts: [String] = []
                if !entry.attributeChanges.isEmpty {
                    detailParts.append(entry.attributeChanges.map(\.title).joined(separator: ", "))
                }
                if entry.kind == .textAndTimingChanged {
                    detailParts.append(formatDelta(startDeltaMs: entry.startDeltaMs, endDeltaMs: entry.endDeltaMs))
                }
                let details = detailParts.isEmpty ? "—" : escapeMarkdownCell(detailParts.joined(separator: "; "))
                lines.append("| \(timestamp) | \(before) | \(after) | \(details) |")
            }
        }

        let timingEntries = diff.entries.filter { $0.kind == .timingChanged || $0.kind == .textAndTimingChanged }
        if !timingEntries.isEmpty {
            lines.append("")
            lines.append("## Timing Adjustments")
            lines.append("")
            lines.append("| Timestamp | Baseline → Current | Δstart / Δend | Cue |")
            lines.append("| --- | --- | --- | --- |")
            for entry in timingEntries {
                let timestamp = "`\(formatTimestamp(entry.startMs))`"
                let beforeSpan = entry.baseline.map { "`\(formatTimestamp($0.startMs))–\(formatTimestamp($0.endMs))`" } ?? "—"
                let afterSpan = entry.current.map { "`\(formatTimestamp($0.startMs))–\(formatTimestamp($0.endMs))`" } ?? "—"
                let delta = formatDelta(startDeltaMs: entry.startDeltaMs, endDeltaMs: entry.endDeltaMs)
                let cueText = escapeMarkdownCell(clipped(entry.current?.text ?? entry.baseline?.text ?? "")).nilIfEmpty ?? "—"
                lines.append("| \(timestamp) | \(beforeSpan) → \(afterSpan) | \(delta) | \(cueText) |")
            }
        }

        let addedEntries = diff.entries.filter { $0.kind == .addedInCurrent }
        if !addedEntries.isEmpty {
            lines.append("")
            lines.append("## Added Cues")
            lines.append("")
            lines.append("| Timestamp | Span | Text |")
            lines.append("| --- | --- | --- |")
            for entry in addedEntries {
                let timestamp = "`\(formatTimestamp(entry.startMs))`"
                let span = entry.current.map { "`\(formatTimestamp($0.startMs))–\(formatTimestamp($0.endMs))`" } ?? "—"
                let text = escapeMarkdownCell(clipped(entry.current?.text ?? "")).nilIfEmpty ?? "—"
                lines.append("| \(timestamp) | \(span) | \(text) |")
            }
        }

        let removedEntries = diff.entries.filter { $0.kind == .removedFromCurrent }
        if !removedEntries.isEmpty {
            lines.append("")
            lines.append("## Removed Cues")
            lines.append("")
            lines.append("| Timestamp | Span | Text |")
            lines.append("| --- | --- | --- |")
            for entry in removedEntries {
                let timestamp = "`\(formatTimestamp(entry.startMs))`"
                let span = entry.baseline.map { "`\(formatTimestamp($0.startMs))–\(formatTimestamp($0.endMs))`" } ?? "—"
                let text = escapeMarkdownCell(clipped(entry.baseline?.text ?? "")).nilIfEmpty ?? "—"
                lines.append("| \(timestamp) | \(span) | \(text) |")
            }
        }

        if diff.styleProfileChanged {
            lines.append("")
            lines.append("## ASS Typography")
            lines.append("")
            lines.append("- **ASS Typography Updated:** Show Preset ASS style profile differs from \(baseline).")
        }

        if !diff.songChanges.isEmpty {
            lines.append("")
            lines.append("## Song Blocks")
            lines.append("")
            for change in diff.songChanges { lines.append("- \(escapeMarkdownCell(singleLine(change.title)))") }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    public static func formatTimestamp(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, seconds, millis)
    }

    public static func escapeMarkdownCell(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .replacingOccurrences(of: "\r", with: "<br>")
    }

    public static func suggestedFilename(episodeTitle: String) -> String {
        let cleaned = singleLine(episodeTitle)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ._"))
        let stem = cleaned.isEmpty ? "episode" : String(cleaned.prefix(80))
        return "\(stem)_v2_patch_notes.md"
    }

    private static func formatDelta(startDeltaMs: Int, endDeltaMs: Int) -> String {
        "Δstart \(signed(startDeltaMs)) ms / Δend \(signed(endDeltaMs)) ms"
    }

    private static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "\(value)"
    }

    private static func singleLine(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let breaks = CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
            scalars.append(breaks ? " " : scalar)
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    private static func clipped(_ text: String, limit: Int = 140) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(max(1, limit - 1))) + "…"
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
