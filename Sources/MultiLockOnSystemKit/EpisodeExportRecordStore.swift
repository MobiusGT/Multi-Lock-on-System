import CryptoKit
import Darwin
import Foundation

// MARK: - 12-15b-1 Persisted Episode Export Records

/// Verification outcome for a recorded episode export (`12-15b-1` writes `.unverifiedExported`;
/// `12-15b-2` upgrades to `.verified` or `.verificationFailed(reason)` after post-mux MKV verification).
public enum ExportVerificationStatus: Hashable, Sendable {
    case unverifiedExported
    case verified
    case verificationFailed(String)

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }

    public var failureReason: String? {
        if case .verificationFailed(let reason) = self { return reason }
        return nil
    }
}

extension ExportVerificationStatus: Codable {
    private enum CodingKeys: String, CodingKey {
        case state
        case reason
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let state = try c.decodeIfPresent(String.self, forKey: .state) ?? "unverifiedExported"
        switch state {
        case "verified":
            self = .verified
        case "verificationFailed":
            self = .verificationFailed(try c.decodeIfPresent(String.self, forKey: .reason) ?? "Verification failed.")
        default:
            self = .unverifiedExported
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .unverifiedExported:
            try c.encode("unverifiedExported", forKey: .state)
        case .verified:
            try c.encode("verified", forKey: .state)
        case .verificationFailed(let reason):
            try c.encode("verificationFailed", forKey: .state)
            try c.encode(reason, forKey: .reason)
        }
    }
}

/// Persisted record of one completed episode export under `Projects/<id>/export_history/<UUID>.json`.
/// Survives `Clear All Job Cache`, tracks the exported subtitle revision and cue baseline for
/// `SeasonProgressMatrixEngine` (`Ready → Exported → Verified → Outdated`) and `12-20a` diffing.
public struct EpisodeExportRecord: Codable, Equatable, Identifiable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var exportedAtMs: Int64
    public var format: SubtitleExportFormat
    public var destinationPaths: [String]
    public var sourceFingerprint: String?
    public var subtitleRevision: Int
    public var cuesSnapshot: [CheckpointCueSnapshot]
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var fontDependencies: [String]
    public var masteringPolicy: MasteringPolicy?
    public var verificationStatus: ExportVerificationStatus

    public init(
        id: UUID = UUID(),
        exportedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now),
        format: SubtitleExportFormat,
        destinationPaths: [String],
        sourceFingerprint: String? = nil,
        subtitleRevision: Int,
        cuesSnapshot: [CheckpointCueSnapshot] = [],
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        fontDependencies: [String] = [],
        masteringPolicy: MasteringPolicy? = nil,
        verificationStatus: ExportVerificationStatus = .unverifiedExported
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.exportedAtMs = exportedAtMs
        self.format = format
        self.destinationPaths = destinationPaths
        self.sourceFingerprint = sourceFingerprint
        self.subtitleRevision = subtitleRevision
        self.cuesSnapshot = cuesSnapshot
        self.assStyleProfile = assStyleProfile
        self.fontDependencies = fontDependencies
        self.masteringPolicy = masteringPolicy
        self.verificationStatus = verificationStatus
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, exportedAtMs, format, destinationPaths, sourceFingerprint
        case subtitleRevision, cuesSnapshot, assStyleProfile, fontDependencies, masteringPolicy, verificationStatus
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        id = try c.decode(UUID.self, forKey: .id)
        exportedAtMs = try c.decodeIfPresent(Int64.self, forKey: .exportedAtMs) ?? 0
        format = try c.decodeIfPresent(SubtitleExportFormat.self, forKey: .format) ?? .combined
        destinationPaths = try c.decodeIfPresent([String].self, forKey: .destinationPaths) ?? []
        sourceFingerprint = try c.decodeIfPresent(String.self, forKey: .sourceFingerprint)
        subtitleRevision = try c.decodeIfPresent(Int.self, forKey: .subtitleRevision) ?? 0
        cuesSnapshot = try c.decodeIfPresent([CheckpointCueSnapshot].self, forKey: .cuesSnapshot) ?? []
        assStyleProfile = try c.decodeIfPresent(ShowPresetASSStyleProfile.self, forKey: .assStyleProfile)
        fontDependencies = try c.decodeIfPresent([String].self, forKey: .fontDependencies) ?? []
        masteringPolicy = try c.decodeIfPresent(MasteringPolicy.self, forKey: .masteringPolicy)
        verificationStatus = try c.decodeIfPresent(ExportVerificationStatus.self, forKey: .verificationStatus) ?? .unverifiedExported
    }

    public var exportedAt: Date {
        Date(timeIntervalSince1970: Double(exportedAtMs) / 1_000)
    }

    public var primaryFilename: String? {
        destinationPaths.first.map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    /// Deterministic positive `Int` revision hash over canonical cue content so revision comparisons
    /// remain stable across app launches and detect any text, timing, style-flag, or membership change.
    public static func computeSubtitleRevision(cues: [CheckpointCueSnapshot]) -> Int {
        var hasher = SHA256()
        let ordered = cues.sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
            if lhs.index != rhs.index { return lhs.index < rhs.index }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        for cue in ordered {
            let line = [
                cue.id.uuidString,
                "\(cue.startMs)",
                "\(cue.endMs)",
                cue.zone.rawValue,
                cue.text,
                cue.secondaryText ?? "",
                cue.isItalic ? "1" : "0",
                cue.isTypeset ? "1" : "0",
                cue.isNoise ? "1" : "0",
                cue.speakerLabel ?? "",
            ].joined(separator: "\u{1F}") + "\u{1E}"
            hasher.update(data: Data(line.utf8))
        }
        let digest = hasher.finalize()
        var value: UInt64 = 0
        for byte in digest.prefix(8) {
            value = (value << 8) | UInt64(byte)
        }
        // Keep strictly positive so 0 stays reserved for unset/empty legacy values when needed.
        let positive = Int(value & 0x7FFF_FFFF_FFFF_FFFF)
        return positive == 0 ? 1 : positive
    }
}

// MARK: - Atomic Local Store (`Projects/<id>/export_history/`)

public enum EpisodeExportRecordStoreError: Error, Equatable, LocalizedError, Sendable {
    case unsafeFilename(String)
    case unsafeDirectory
    case unsafeFile(String)
    case notFound(UUID)
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .unsafeFilename(let name): "“\(name)” isn’t a safe export history filename."
        case .unsafeDirectory: "The export history folder isn’t a regular folder."
        case .unsafeFile(let name): "The export history file “\(name)” isn’t a regular file."
        case .notFound: "This export record no longer exists."
        case .tooLarge: "This export record is too large to save."
        }
    }
}

/// Persists `EpisodeExportRecord` JSON files atomically (owner-only `0o600`) under
/// `Projects/<id>/export_history/` via `ProjectStorageLayout`. Symlinks, hard links, and path traversal
/// are strictly rejected, and records survive `StageCacheManager.clearJobCache` / `clearAllJobCaches`.
public struct EpisodeExportRecordStore: Equatable, Sendable {
    public static let folderName = ProjectStorageLayout.Folder.exportHistory.rawValue
    static let fileLimit = 64 * 1024 * 1024

    public let directory: URL
    private let project: ProjectStorageLayout.Project?

    public init(directory: URL) {
        self.directory = directory
        self.project = nil
    }

    init(project: ProjectStorageLayout.Project) {
        self.project = project
        self.directory = project.path(.exportHistory)
    }

    public static func forJob(_ jobUID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(jobUID).exportHistory
    }

    public static func forSubCompareSession(_ sessionID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(sessionID).exportHistory
    }

    // MARK: Filenames

    public static func filename(for id: UUID) -> String { "\(id.uuidString).json" }

    /// The record ID for a canonical `<UUID>.json` name; nil for anything else, including `..`, `/`, and `\`.
    public static func recordID(fromFilename name: String) -> UUID? {
        guard name.hasSuffix(".json"), !name.contains("/"), !name.contains("\\"), !name.contains(".."),
              let id = UUID(uuidString: String(name.dropLast(5))), filename(for: id) == name
        else { return nil }
        return id
    }

    func fileURL(forFilename name: String) throws -> URL {
        _ = try project?.directory(for: .exportHistory)
        guard Self.recordID(fromFilename: name) != nil else { throw EpisodeExportRecordStoreError.unsafeFilename(name) }
        guard isSafeDirectory(allowMissing: true) else { throw EpisodeExportRecordStoreError.unsafeDirectory }
        guard let url = SafeFiles.child(directory, filename: name, extensions: ["json"]) else {
            throw EpisodeExportRecordStoreError.unsafeFilename(name)
        }
        return url
    }

    func isSafeDirectory(allowMissing: Bool) -> Bool {
        guard let exists = try? ProjectStorageLayout.checkDirectory(directory) else { return false }
        return exists || allowMissing
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    // MARK: Save / Load / List / Latest / Delete

    /// Writes the record atomically with owner-only `0o600` permissions.
    public func save(_ record: EpisodeExportRecord) throws {
        _ = try project?.directory(for: .exportHistory)
        guard isSafeDirectory(allowMissing: true) else { throw EpisodeExportRecordStoreError.unsafeDirectory }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard isSafeDirectory(allowMissing: false) else { throw EpisodeExportRecordStoreError.unsafeDirectory }

        let name = Self.filename(for: record.id)
        let url = try fileURL(forFilename: name)
        guard SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw EpisodeExportRecordStoreError.unsafeFile(name)
        }
        let data = try Self.encode(record)
        guard data.count <= Self.fileLimit else { throw EpisodeExportRecordStoreError.tooLarge }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func load(id: UUID) throws -> EpisodeExportRecord {
        try load(filename: Self.filename(for: id))
    }

    /// Loads `<UUID>.json`, refusing symlinks, hard links, oversized files, or ID mismatches.
    public func load(filename: String) throws -> EpisodeExportRecord {
        let url = try fileURL(forFilename: filename)
        guard let id = Self.recordID(fromFilename: filename) else {
            throw EpisodeExportRecordStoreError.unsafeFilename(filename)
        }
        guard Self.exists(url) else { throw EpisodeExportRecordStoreError.notFound(id) }
        guard SafeFiles.regular(url, limit: Self.fileLimit) else {
            throw EpisodeExportRecordStoreError.unsafeFile(filename)
        }
        let record = try JSONDecoder().decode(EpisodeExportRecord.self, from: SafeFiles.read(url, limit: Self.fileLimit))
        guard record.id == id else { throw EpisodeExportRecordStoreError.unsafeFile(filename) }
        return record
    }

    /// Every readable export record, newest first. Unsafe, foreign, or unreadable entries are skipped.
    public func list() throws -> [EpisodeExportRecord] {
        _ = try project?.directory(for: .exportHistory)
        guard isSafeDirectory(allowMissing: true) else { throw EpisodeExportRecordStoreError.unsafeDirectory }
        guard Self.exists(directory) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let decoder = JSONDecoder()
        var records: [EpisodeExportRecord] = []
        for name in names {
            guard let id = Self.recordID(fromFilename: name),
                  let url = SafeFiles.child(directory, filename: name, extensions: ["json"]),
                  SafeFiles.regular(url, limit: Self.fileLimit),
                  let data = try? SafeFiles.read(url, limit: Self.fileLimit),
                  let record = try? decoder.decode(EpisodeExportRecord.self, from: data),
                  record.id == id
            else { continue }
            records.append(record)
        }
        return Self.newestFirst(records)
    }

    /// Returns the most recent readable export record, or `nil` when none have been saved.
    public func latest() throws -> EpisodeExportRecord? {
        try list().first
    }

    public func delete(id: UUID) throws {
        try delete(filename: Self.filename(for: id))
    }

    public func delete(filename: String) throws {
        let url = try fileURL(forFilename: filename)
        guard Self.exists(url) else { return }
        guard SafeFiles.regular(url, limit: Self.fileLimit) else {
            throw EpisodeExportRecordStoreError.unsafeFile(filename)
        }
        try FileManager.default.removeItem(at: url)
    }

    public static func newestFirst(_ records: [EpisodeExportRecord]) -> [EpisodeExportRecord] {
        records.sorted {
            if $0.exportedAtMs != $1.exportedAtMs { return $0.exportedAtMs > $1.exportedAtMs }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func encode(_ record: EpisodeExportRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(record)
    }
}
