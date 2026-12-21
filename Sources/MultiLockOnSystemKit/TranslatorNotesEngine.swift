import Foundation

// MARK: - 12-21c-2 Cue-Attached Translator Notes

/// Controls where a cue-attached translator note appears on export.
public enum TranslatorNoteVisibility: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Emitted as a top-aligned (`\an8`) `TLNote` style cue during `.ass` export.
    case assTopStyle
    /// Excluded from `.ass` dialogue; emitted into `<stem>_release_notes.md`.
    case releaseNotesMarkdown
    /// Kept strictly inside the project for collaborator/QC reference; never exported.
    case hiddenInternal

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .assTopStyle: "ASS Top Style (TLNote)"
        case .releaseNotesMarkdown: "Release Notes (.md)"
        case .hiddenInternal: "Hidden Internal"
        }
    }

    public var shortTitle: String {
        switch self {
        case .assTopStyle: "ASS Top"
        case .releaseNotesMarkdown: "Release Notes"
        case .hiddenInternal: "Internal"
        }
    }

    public var symbolName: String {
        switch self {
        case .assTopStyle: "captions.bubble"
        case .releaseNotesMarkdown: "doc.text"
        case .hiddenInternal: "eye.slash"
        }
    }
}

/// One cue-attached translator note persisted under `Projects/<id>/translator_notes/notes.json`.
public struct TranslatorNoteRecord: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let suggestedCategories: [String] = [
        "Cultural",
        "Wordplay",
        "Terminology",
        "QC Note",
    ]
    public static let maxNoteLength = 4_000
    public static let maxCategoryLength = 64

    public var id: UUID
    public var cueID: UUID
    public var startMs: Int
    public var endMs: Int
    public var noteText: String
    public var category: String?
    public var visibility: TranslatorNoteVisibility
    public var updatedAtMs: Int64

    public init(
        id: UUID = UUID(),
        cueID: UUID,
        startMs: Int,
        endMs: Int,
        noteText: String,
        category: String? = nil,
        visibility: TranslatorNoteVisibility = .releaseNotesMarkdown,
        updatedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.id = id
        self.cueID = cueID
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.noteText = Self.sanitizedNoteText(noteText)
        self.category = Self.sanitizedCategory(category)
        self.visibility = visibility
        self.updatedAtMs = updatedAtMs
    }

    private enum CodingKeys: String, CodingKey {
        case id, cueID, startMs, endMs, noteText, category, visibility, updatedAtMs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let cueID = try c.decode(UUID.self, forKey: .cueID)
        let startMs = try c.decodeIfPresent(Int.self, forKey: .startMs) ?? 0
        let endMs = try c.decodeIfPresent(Int.self, forKey: .endMs) ?? startMs
        let noteText = try c.decodeIfPresent(String.self, forKey: .noteText) ?? ""
        let category = try c.decodeIfPresent(String.self, forKey: .category)
        let rawVis = try c.decodeIfPresent(String.self, forKey: .visibility) ?? ""
        let visibility = TranslatorNoteVisibility(rawValue: rawVis) ?? .releaseNotesMarkdown
        let updatedAtMs = try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0
        self.init(
            id: id,
            cueID: cueID,
            startMs: startMs,
            endMs: endMs,
            noteText: noteText,
            category: category,
            visibility: visibility,
            updatedAtMs: updatedAtMs
        )
    }

    public var updatedAt: Date {
        Date(timeIntervalSince1970: Double(updatedAtMs) / 1_000)
    }

    public static func sanitizedNoteText(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let kept = normalized.unicodeScalars.filter { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }
        return String(String(kept).trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNoteLength))
    }

    public static func sanitizedCategory(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let kept = raw.unicodeScalars.map { scalar -> UnicodeScalar in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                return " "
            }
            return scalar
        }
        let cleaned = String(String(String.UnicodeScalarView(kept))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(maxCategoryLength))
        return cleaned.isEmpty ? nil : cleaned
    }
}

// MARK: - Atomic Local Store (`Projects/<id>/translator_notes/notes.json`)

public enum TranslatorNotesStoreError: Error, Equatable, LocalizedError, Sendable {
    case unsafeDirectory
    case unsafeNotesFile
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .unsafeDirectory: "The translator notes folder isn’t a regular folder."
        case .unsafeNotesFile: "The translator notes file isn’t a regular file."
        case .tooLarge: "Translator notes exceed the maximum safe file size."
        }
    }
}

/// Persists cue-attached translator notes atomically (`0o600`, symlink/traversal confined) under
/// `Projects/<id>/translator_notes/notes.json`. Never touches `Cache/` and survives cache purges.
public struct TranslatorNotesStore: Equatable, Sendable {
    public static let folderName = ProjectStorageLayout.Folder.translatorNotes.rawValue
    public static let filename = "notes.json"
    static let fileLimit = 16 * 1024 * 1024

    public let directory: URL
    private let project: ProjectStorageLayout.Project?

    public init(directory: URL) {
        self.directory = directory
        self.project = nil
    }

    init(project: ProjectStorageLayout.Project) {
        self.project = project
        self.directory = project.path(.translatorNotes)
    }

    public static func forJob(_ jobUID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(jobUID).translatorNotes
    }

    public static func forSubCompareSession(_ sessionID: UUID, rootDirectory: URL) -> Self {
        ProjectStorageLayout(baseURL: rootDirectory).project(sessionID).translatorNotes
    }

    public var notesURL: URL {
        directory.appending(path: Self.filename, directoryHint: .notDirectory)
    }

    private func prepare(create: Bool = false) throws {
        do {
            if let project {
                _ = try project.directory(for: .translatorNotes, create: create)
            } else {
                try ProjectStorageLayout.checkDirectory(directory, create: create)
            }
        } catch {
            throw TranslatorNotesStoreError.unsafeDirectory
        }
    }

    /// Loads every persisted translator note in deterministic timestamp order. Missing file returns `[]`.
    public func load() throws -> [TranslatorNoteRecord] {
        try prepare(create: false)
        guard SafeFiles.regular(notesURL, limit: Self.fileLimit, allowMissing: true) else {
            throw TranslatorNotesStoreError.unsafeNotesFile
        }
        var info = stat()
        if lstat(notesURL.path, &info) != 0 {
            guard errno == ENOENT else { throw TranslatorNotesStoreError.unsafeNotesFile }
            return []
        }
        let data = try SafeFiles.read(notesURL, limit: Self.fileLimit)
        let decoded = try JSONDecoder().decode([TranslatorNoteRecord].self, from: data)
        return Self.ordered(decoded)
    }

    /// Writes `notes` atomically with `0o600` permissions.
    public func save(_ notes: [TranslatorNoteRecord]) throws {
        try prepare(create: true)
        guard SafeFiles.regular(notesURL, limit: Int.max, allowMissing: true) else {
            throw TranslatorNotesStoreError.unsafeNotesFile
        }
        let ordered = Self.ordered(notes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(ordered)
        guard data.count <= Self.fileLimit else {
            throw TranslatorNotesStoreError.tooLarge
        }
        let staged = directory.appending(path: ".\(UUID().uuidString).tmp")
        try data.write(to: staged, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: staged) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
        guard rename(staged.path, notesURL.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    @discardableResult
    public func upsert(_ note: TranslatorNoteRecord) throws -> [TranslatorNoteRecord] {
        var notes = try load()
        notes.removeAll { $0.id == note.id }
        notes.append(note)
        let sorted = Self.ordered(notes)
        try save(sorted)
        return sorted
    }

    @discardableResult
    public func delete(id: UUID) throws -> [TranslatorNoteRecord] {
        let next = try load().filter { $0.id != id }
        try save(next)
        return next
    }

    public func notes(forCueID cueID: UUID) throws -> [TranslatorNoteRecord] {
        try load().filter { $0.cueID == cueID }
    }

    public static func ordered(_ notes: [TranslatorNoteRecord]) -> [TranslatorNoteRecord] {
        notes.sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
            if lhs.updatedAtMs != rhs.updatedAtMs { return lhs.updatedAtMs < rhs.updatedAtMs }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

// MARK: - ASS & Markdown Release Notes Exporter

/// Generates optional ASS `TLNote` top-style lines and `<stem>_release_notes.md` Markdown sections.
public enum TranslatorNotesExporter: Sendable {
    public static let assStyleName = "TLNote"
    public static let markdownHeading = "## Translator Notes"

    /// Returns active `.assTopStyle` notes with non-empty text, sorted deterministically.
    public static func visibleASSNotes(from notes: [TranslatorNoteRecord]) -> [TranslatorNoteRecord] {
        TranslatorNotesStore.ordered(
            notes.filter {
                $0.visibility == .assTopStyle
                    && !$0.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        )
    }

    /// Compact, clean top-aligned (`\an8`) `Style: TLNote,...` definition scaled to `playResY`.
    public static func assStyleLine(
        baseStyle: ASSStyleOptions,
        styleProfile: ShowPresetASSStyleProfile?,
        playResY: Int
    ) -> String {
        let scale = Double(max(240, playResY)) / 1080.0
        if let profile = styleProfile {
            let ref = profile.topStyle
            let fontName = sanitizeStyleField(ref.fontName)
            let fontSize = max(12, Int((ref.fontSize * 0.82 * scale).rounded()))
            let outline = String(format: "%.1f", max(0.0, ref.outlineWidth * 0.85 * scale))
            let shadow = String(format: "%.1f", max(0.0, ref.shadowDepth * 0.85 * scale))
            let marginL = max(16, Int((Double(ref.marginL) * scale).rounded()))
            let marginR = max(16, Int((Double(ref.marginR) * scale).rounded()))
            let marginV = max(8, Int((Double(max(16, ref.marginV / 2)) * scale).rounded()))
            return "Style: \(assStyleName),\(fontName),\(fontSize),&H00F2F6FF,&H000000FF,\(ref.outlineColor.assHex),\(ref.backColor.assHex),0,0,0,0,100,100,0,0,1,\(outline),\(shadow),8,\(marginL),\(marginR),\(marginV),1"
        }

        let fontName = sanitizeStyleField(baseStyle.assFontName)
        let fontSize = max(12, Int((Double(baseStyle.assFontSize) * 0.76 * scale).rounded()))
        let outline = String(format: "%.1f", max(0.0, baseStyle.assOutlineWidth * 0.85 * scale))
        let shadow = String(format: "%.1f", max(0.0, baseStyle.assShadowDepth * 0.85 * scale))
        let marginLR = max(16, Int((64.0 * scale).rounded()))
        let marginV = max(8, Int((Double(max(16, baseStyle.assMarginV / 2)) * scale).rounded()))
        return "Style: \(assStyleName),\(fontName),\(fontSize),&H00F2F6FF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,\(outline),\(shadow),8,\(marginLR),\(marginLR),\(marginV),1"
    }

    /// Emits `Dialogue:` lines for visible `.assTopStyle` notes using the `TLNote` style and `\an8`.
    public static func assDialogueLines(
        notes: [TranslatorNoteRecord],
        timingOffsetMs: Int = 0,
        blurTag: String? = nil
    ) -> [String] {
        let visible = visibleASSNotes(from: notes)
        guard !visible.isEmpty else { return [] }
        return visible.map { note in
            let shiftedStart = min(SubtitleTime.limit - 10, max(0, SubtitleTime.clamp(note.startMs) + SubtitleTime.clamp(timingOffsetMs)))
            let shiftedEnd = max(shiftedStart + 10, SubtitleTime.clamp(note.endMs) + SubtitleTime.clamp(timingOffsetMs))
            let start = ASSExporter.formatTimestamp(shiftedStart)
            let end = ASSExporter.formatTimestamp(shiftedEnd)
            let actor = sanitizeEventName(note.category ?? "TL")
            var tags: [String] = []
            if let blurTag, !blurTag.isEmpty { tags.append(blurTag) }
            tags.append("\\an8")
            let escaped = escapeASSText(note.noteText)
            return "Dialogue: 2,\(start),\(end),\(assStyleName),\(actor),0,0,0,,{\(tags.joined())}\(escaped)"
        }
    }

    /// Renders a `## Translator Notes` Markdown section for `<stem>_release_notes.md`.
    /// Returns an empty string when no notes qualify so appending it changes nothing.
    /// Hidden internal notes are NEVER emitted.
    public static func renderReleaseNotesMarkdown(
        notes: [TranslatorNoteRecord],
        includeASSTopStyleNotes: Bool = false
    ) -> String {
        let selected = TranslatorNotesStore.ordered(
            notes.filter { note in
                let trimmed = note.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return false }
                switch note.visibility {
                case .releaseNotesMarkdown: return true
                case .assTopStyle: return includeASSTopStyleNotes
                case .hiddenInternal: return false
                }
            }
        )
        guard !selected.isEmpty else { return "" }

        var lines: [String] = [
            markdownHeading,
            "",
            "- **Translator Notes:** \(selected.count)",
            "",
            "| Timestamp | Category | Note |",
            "| --- | --- | --- |",
        ]
        for note in selected {
            let start = ReleaseNotesBuilder.formatTimestamp(note.startMs)
            let end = ReleaseNotesBuilder.formatTimestamp(note.endMs)
            let category = escapeMarkdownCell(note.category ?? "General")
            let body = escapeMarkdownCell(note.noteText)
            lines.append("| `\(start) → \(end)` | \(category) | \(body) |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Deterministic hash token covering visible `.assTopStyle` notes for `MasteringFingerprint`.
    /// Returns `nil` when no visible `.assTopStyle` notes exist so fingerprints without TLNotes stay unchanged.
    public static func masteringFingerprintPart(for notes: [TranslatorNoteRecord]) -> String? {
        let visible = visibleASSNotes(from: notes)
        guard !visible.isEmpty else { return nil }
        return visible
            .map { note in
                [
                    note.cueID.uuidString.lowercased(),
                    "\(note.startMs)",
                    "\(note.endMs)",
                    note.category ?? "",
                    note.noteText,
                ].joined(separator: "|")
            }
            .joined(separator: "\u{1E}")
    }

    private static func escapeASSText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .replacingOccurrences(of: "{", with: "\\{")
            .replacingOccurrences(of: "}", with: "\\}")
            .replacingOccurrences(of: "\n", with: "\\N")
    }

    private static func sanitizeStyleField(_ text: String) -> String {
        let cleaned = text
            .components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ")
            .replacingOccurrences(of: ",", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Arial" : cleaned
    }

    private static func sanitizeEventName(_ text: String) -> String {
        let cleaned = text
            .components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
            .joined(separator: " ")
            .replacingOccurrences(of: ",", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "TL" : cleaned
    }

    private static func escapeMarkdownCell(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .replacingOccurrences(of: "\r", with: "<br>")
    }
}
