import CryptoKit
import Foundation

// MARK: - 12-21c-2 CSV & OOXML (.xlsx) Round-Trip Engine

/// Supported spreadsheet formats for translation round-trip.
public enum SpreadsheetFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case csv
    case xlsx

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    public var title: String {
        switch self {
        case .csv: "CSV (.csv)"
        case .xlsx: "Excel Workbook (.xlsx)"
        }
    }
}

/// Export configuration for CSV and OOXML `.xlsx` translation round-trip sheets.
public struct SpreadsheetExportOptions: Equatable, Sendable {
    /// Prepends a UTF-8 BOM (`0xEF 0xBB 0xBF`) to `.csv` output so Excel preserves Japanese & UTF-8 characters.
    public var includeUTF8BOM: Bool
    /// Prefixes cells starting with `=`, `+`, `-`, `@`, `\t`, or `\r` with a single quote (`'`) to neutralize
    /// spreadsheet formula injection in untrusted viewers. The versioned escape map preserves literal dialogue.
    public var neutralizeFormulas: Bool
    /// Worksheet tab name for `.xlsx` exports.
    public var worksheetName: String

    public static let `default` = SpreadsheetExportOptions()

    public init(
        includeUTF8BOM: Bool = true,
        neutralizeFormulas: Bool = true,
        worksheetName: String = "Subtitles"
    ) {
        self.includeUTF8BOM = includeUTF8BOM
        self.neutralizeFormulas = neutralizeFormulas
        self.worksheetName = worksheetName
    }
}

/// Canonical episode cue input used for both spreadsheet export and conflict-aware re-import.
public struct SpreadsheetCueInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var speaker: String
    public var style: String
    public var isTypeset: Bool
    public var sourceText: String
    public var currentText: String
    public var notes: [TranslatorNoteRecord]
    public var translatorNote: String
    public var locks: CueLockFlags

    public init(
        id: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        speaker: String = "",
        style: String = "Default",
        isTypeset: Bool = false,
        sourceText: String = "",
        currentText: String,
        notes: [TranslatorNoteRecord] = [],
        translatorNote: String = "",
        locks: CueLockFlags = []
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.speaker = speaker
        self.style = style
        self.isTypeset = isTypeset
        self.sourceText = sourceText
        self.currentText = currentText
        self.notes = notes.filter { $0.visibility != .hiddenInternal }
        self.translatorNote = translatorNote
        self.locks = locks
    }
}

/// One row parsed from an imported `.csv` or `.xlsx` file.
public struct SpreadsheetParsedRow: Equatable, Sendable {
    public var rowNumber: Int
    public var rawCueID: String
    public var cueID: UUID?
    public var index: Int?
    public var startTime: String
    public var endTime: String
    public var speaker: String
    public var style: String
    public var isTypeset: Bool?
    public var sourceText: String
    public var baselineText: String
    public var baselineHash: String
    public var translatedText: String
    public var translatorNote: String
    public var noteID: UUID?
    public var visibility: TranslatorNoteVisibility = .releaseNotesMarkdown
    public var noteHash: String = ""
    public var locksRaw: String
    public var hasTranslatorNoteColumn: Bool

    public init(
        rowNumber: Int,
        rawCueID: String,
        cueID: UUID?,
        index: Int? = nil,
        startTime: String = "",
        endTime: String = "",
        speaker: String = "",
        style: String = "",
        isTypeset: Bool? = nil,
        sourceText: String = "",
        baselineText: String = "",
        baselineHash: String = "",
        translatedText: String = "",
        translatorNote: String = "",
        locksRaw: String = "",
        hasTranslatorNoteColumn: Bool = true
    ) {
        self.rowNumber = rowNumber
        self.rawCueID = rawCueID
        self.cueID = cueID
        self.index = index
        self.startTime = startTime
        self.endTime = endTime
        self.speaker = speaker
        self.style = style
        self.isTypeset = isTypeset
        self.sourceText = sourceText
        self.baselineText = baselineText
        self.baselineHash = baselineHash
        self.translatedText = translatedText
        self.translatorNote = translatorNote
        self.locksRaw = locksRaw
        self.hasTranslatorNoteColumn = hasTranslatorNoteColumn
    }
}

/// Translator-note delta discovered on a matched spreadsheet row.
public struct SpreadsheetNoteChange: Equatable, Sendable {
    public var noteID: UUID?
    public var visibility: TranslatorNoteVisibility = .releaseNotesMarkdown
    public var currentNote: String
    public var importedNote: String

    public init(currentNote: String, importedNote: String) {
        self.currentNote = currentNote
        self.importedNote = importedNote
    }
}

/// Classification of one spreadsheet row compared against the live episode cues.
public enum SpreadsheetImportRowStatus: Equatable, Sendable {
    case unchanged
    case cleanUpdate(currentText: String, importedText: String, noteChange: SpreadsheetNoteChange?)
    case staleConflict(currentText: String, baselineText: String, importedText: String, noteChange: SpreadsheetNoteChange?)
    case lockedSkipped(locks: CueLockFlags, importedText: String)
    case unknownCueID(rawCueID: String, rowNumber: Int)
}

/// One analyzed spreadsheet row ready for user review and conflict resolution.
public struct SpreadsheetImportRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var cueID: UUID?
    public var cueIndex: Int
    public var startMs: Int
    public var endMs: Int
    public var rowNumber: Int
    public var status: SpreadsheetImportRowStatus

    public init(
        id: String,
        cueID: UUID?,
        cueIndex: Int,
        startMs: Int,
        endMs: Int,
        rowNumber: Int,
        status: SpreadsheetImportRowStatus
    ) {
        self.id = id
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.endMs = endMs
        self.rowNumber = rowNumber
        self.status = status
    }

    public var isStaleConflict: Bool {
        if case .staleConflict = status { return true }
        return false
    }

    public var isCleanUpdate: Bool {
        if case .cleanUpdate = status { return true }
        return false
    }

    public var isLockedSkipped: Bool {
        if case .lockedSkipped = status { return true }
        return false
    }
}

/// User choice for resolving a `.staleConflict` row.
public enum SpreadsheetConflictResolution: String, CaseIterable, Codable, Identifiable, Sendable {
    case keepCurrent
    case useImported

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keepCurrent: "Keep Current"
        case .useImported: "Use Imported"
        }
    }
}

/// Complete re-import analysis comparing parsed spreadsheet rows against current episode cues.
public struct SpreadsheetImportPlan: Equatable, Sendable {
    public var expectedCues: [UUID: SpreadsheetCueInput] = [:]
    public var format: SpreadsheetFormat
    public var rows: [SpreadsheetImportRow]
    public var cleanUpdateCount: Int
    public var staleConflictCount: Int
    public var skippedLockedCount: Int
    public var unchangedCount: Int
    public var unknownCueCount: Int

    public init(
        format: SpreadsheetFormat,
        rows: [SpreadsheetImportRow],
        cleanUpdateCount: Int,
        staleConflictCount: Int,
        skippedLockedCount: Int,
        unchangedCount: Int,
        unknownCueCount: Int
    ) {
        self.format = format
        self.rows = rows
        self.cleanUpdateCount = cleanUpdateCount
        self.staleConflictCount = staleConflictCount
        self.skippedLockedCount = skippedLockedCount
        self.unchangedCount = unchangedCount
        self.unknownCueCount = unknownCueCount
    }

    public var cleanUpdateRows: [SpreadsheetImportRow] { rows.filter(\.isCleanUpdate) }
    public var staleConflictRows: [SpreadsheetImportRow] { rows.filter(\.isStaleConflict) }
    public var lockedSkippedRows: [SpreadsheetImportRow] { rows.filter(\.isLockedSkipped) }
    public var actionableCount: Int { cleanUpdateCount + staleConflictCount }
}

/// A translator-note update included in an approved spreadsheet apply plan.
public struct SpreadsheetNoteUpdate: Equatable, Sendable {
    public var cueID: UUID
    public var startMs: Int
    public var endMs: Int
    public var noteID: UUID?
    public var visibility: TranslatorNoteVisibility = .releaseNotesMarkdown
    public var previousNote: String
    public var updatedNote: String

    public init(cueID: UUID, startMs: Int, endMs: Int, previousNote: String, updatedNote: String) {
        self.cueID = cueID
        self.startMs = startMs
        self.endMs = endMs
        self.previousNote = previousNote
        self.updatedNote = updatedNote
    }
}

/// Concrete text and translator-note changes bridged through `CheckpointDiffEngine` for atomic `⌘Z` commit.
public struct SpreadsheetApplyPlan: Equatable, Sendable {
    public var skippedStaleCount = 0
    public var expectedCues: [UUID: SpreadsheetCueInput] = [:]
    public var diff: CheckpointDiffResult
    public var textUpdatesByCueID: [UUID: String]
    public var noteUpdates: [SpreadsheetNoteUpdate]
    public var skippedLockedCount: Int

    public init(
        diff: CheckpointDiffResult,
        textUpdatesByCueID: [UUID: String],
        noteUpdates: [SpreadsheetNoteUpdate],
        skippedLockedCount: Int
    ) {
        self.diff = diff
        self.textUpdatesByCueID = textUpdatesByCueID
        self.noteUpdates = noteUpdates
        self.skippedLockedCount = skippedLockedCount
    }

    public var isEmpty: Bool {
        textUpdatesByCueID.isEmpty && noteUpdates.isEmpty
    }
}

public enum SpreadsheetRoundTripError: Error, Equatable, LocalizedError, Sendable {
    case emptyFile
    case missingRequiredColumns([String])
    case unsupportedFormat(String)
    case invalidXLSX(String)
    case invalidCSV(String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyFile: "The spreadsheet file is empty."
        case .missingRequiredColumns(let cols): "Missing required columns: \(cols.joined(separator: ", "))."
        case .unsupportedFormat(let ext): "Unsupported spreadsheet format “.\(ext)”. Choose a .csv or .xlsx file."
        case .invalidXLSX(let detail): "Couldn’t read the Excel (.xlsx) workbook: \(detail)"
        case .invalidCSV(let detail): "Couldn’t parse the CSV file: \(detail)"
        case .ioFailed(let detail): "Spreadsheet file I/O failed: \(detail)"
        }
    }
}

// MARK: - Engine

public enum SpreadsheetRoundTripEngine: Sendable {
    /// Stable column headers exported in order.
    public static let columns: [String] = [
        "cue_id",
        "index",
        "start_time",
        "end_time",
        "speaker",
        "style",
        "is_typeset",
        "source_text",
        "baseline_text",
        "baseline_hash",
        "translated_text",
        "translator_note",
        "locks", "note_id", "note_visibility", "note_baseline_hash", "mls_csv_v1",
    ]

    /// Deterministic SHA-256 hex digest of normalized cue text (canonical LF line endings).
    public static func textHash(_ text: String) -> String {
        let canonical = normalizeNewlines(text)
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Formats `CueLockFlags` into a compact human-readable token (e.g. `""`, `"text"`, `"timing"`, `"text,timing"`).
    public static func formatLocks(_ locks: CueLockFlags) -> String {
        var parts: [String] = []
        if locks.isTextLocked { parts.append("text") }
        if locks.isTimingLocked { parts.append("timing") }
        return parts.joined(separator: ",")
    }

    /// Formats milliseconds as `HH:MM:SS.mmm`.
    public static func formatTimestamp(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, seconds, millis)
    }

    // MARK: - Export

    /// Builds raw tabular string rows (header + data rows) for CSV or XLSX serialization.
    public static func buildTable(
        cues: [SpreadsheetCueInput],
        options: SpreadsheetExportOptions = .default
    ) -> [[String]] {
        let ordered = cues.sorted { lhs, rhs in
            if lhs.index != rhs.index { return lhs.index < rhs.index }
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var rows: [[String]] = [columns]
        rows.reserveCapacity(ordered.count + 1)

        for cue in ordered {
            let baseline = normalizeNewlines(cue.currentText)
            let hash = textHash(baseline)
            let notes: [TranslatorNoteRecord?] = cue.notes.isEmpty ? [nil] : cue.notes.map(Optional.some)
            for note in notes {
                let text = normalizeNewlines(note?.noteText ?? cue.translatorNote)
                var row = [
                    cue.id.uuidString, "\(cue.index)", formatTimestamp(cue.startMs), formatTimestamp(cue.endMs),
                    normalizeNewlines(cue.speaker), normalizeNewlines(cue.style), cue.isTypeset ? "true" : "false", normalizeNewlines(cue.sourceText),
                    baseline, hash, baseline, text, formatLocks(cue.locks), note?.id.uuidString ?? "",
                    note?.visibility.rawValue ?? "", textHash(text),
                ]
                // Bind each escape to its original value and column. Never strip an editor's apostrophe.
                var escaped: [String] = []
                if options.neutralizeFormulas {
                    for i in row.indices where needsEscape(row[i]) {
                        escaped.append(columns[i] + "=" + textHash(row[i]))
                        row[i] = "'" + row[i]
                    }
                }
                row.append(escaped.joined(separator: "|"))
                rows.append(row)
            }
        }
        return rows
    }

    /// Encodes cues to RFC 4180 CSV bytes (optional UTF-8 BOM).
    public static func exportCSV(
        cues: [SpreadsheetCueInput],
        options: SpreadsheetExportOptions = .default
    ) -> Data {
        let table = buildTable(cues: cues, options: options)
        let body = table.map { row in
            row.map(escapeCSVField).joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"

        var data = Data()
        if options.includeUTF8BOM {
            data.append(contentsOf: [0xEF, 0xBB, 0xBF])
        }
        data.append(Data(body.utf8))
        return data
    }

    /// Encodes cues to a standards-compliant OOXML `.xlsx` workbook via `SafeZipArchive`.
    public static func exportXLSX(
        cues: [SpreadsheetCueInput],
        options: SpreadsheetExportOptions = .default
    ) throws -> Data {
        var literal = options
        literal.neutralizeFormulas = false
        let table = buildTable(cues: cues, options: literal)
        return try encodeXLSXTable(table, worksheetName: options.worksheetName)
    }

    /// Writes cues to a `.csv` or `.xlsx` file atomically.
    public static func export(
        cues: [SpreadsheetCueInput],
        format: SpreadsheetFormat,
        to url: URL,
        options: SpreadsheetExportOptions = .default
    ) throws {
        guard url.isFileURL, SafeFiles.regular(url, limit: Int.max, allowMissing: true) else {
            throw SpreadsheetRoundTripError.ioFailed("Destination '\(url.lastPathComponent)' is not a regular file.")
        }
        let data: Data
        switch format {
        case .csv:
            data = exportCSV(cues: cues, options: options)
        case .xlsx:
            data = try exportXLSX(cues: cues, options: options)
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw SpreadsheetRoundTripError.ioFailed(error.localizedDescription)
        }
    }

    // MARK: - Import & Parsing

    /// Reads and parses a `.csv` or `.xlsx` file from disk, enforcing `SafeZipLimits` for `.xlsx`.
    public static func parseFile(
        at url: URL,
        limits: SafeZipLimits = .default
    ) throws -> (format: SpreadsheetFormat, rows: [SpreadsheetParsedRow]) {
        let ext = url.pathExtension.lowercased()
        guard let format = SpreadsheetFormat(rawValue: ext) else {
            throw SpreadsheetRoundTripError.unsupportedFormat(ext)
        }
        let data: Data
        do {
            data = try SafeFiles.read(url, limit: limits.maxCompressedArchiveBytes)
        } catch {
            throw SpreadsheetRoundTripError.ioFailed(error.localizedDescription)
        }
        let rows = try parse(data: data, format: format, limits: limits)
        return (format, rows)
    }

    /// Parses in-memory `.csv` or `.xlsx` bytes into structured `SpreadsheetParsedRow`s.
    public static func parse(
        data: Data,
        format: SpreadsheetFormat,
        limits: SafeZipLimits = .default
    ) throws -> [SpreadsheetParsedRow] {
        let table: [[String]]
        switch format {
        case .csv:
            table = try parseCSVTable(data: data)
        case .xlsx:
            table = try parseXLSXTable(data: data, limits: limits)
        }
        return try mapTableToRows(table, csv: format == .csv)
    }

    // MARK: - Conflict Planning & CheckpointDiff Bridge

    /// Compares parsed spreadsheet rows against live episode cues and flags clean updates, stale conflicts,
    /// locked cues, unchanged rows, and unknown cue IDs.
    public static func planImport(
        parsedRows: [SpreadsheetParsedRow],
        currentCues: [SpreadsheetCueInput],
        format: SpreadsheetFormat
    ) -> SpreadsheetImportPlan {
        let cuesByID = Dictionary(currentCues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var results: [SpreadsheetImportRow] = []
        results.reserveCapacity(parsedRows.count)

        var cleanCount = 0
        var staleCount = 0
        var lockedCount = 0
        var unchangedCount = 0
        var unknownCount = 0

        for row in parsedRows {
            guard let cueID = row.cueID, let liveCue = cuesByID[cueID] else {
                unknownCount += 1
                results.append(
                    SpreadsheetImportRow(
                        id: "unknown-\(row.rowNumber)-\(row.rawCueID)",
                        cueID: nil,
                        cueIndex: row.index ?? 0,
                        startMs: 0,
                        endMs: 0,
                        rowNumber: row.rowNumber,
                        status: .unknownCueID(rawCueID: row.rawCueID, rowNumber: row.rowNumber)
                    )
                )
                continue
            }

            let currentText = normalizeNewlines(liveCue.currentText)
            let baselineText = normalizeNewlines(row.baselineText)
            let importedText = normalizeNewlines(row.translatedText)

            let original = liveCue.notes.first { $0.id == row.noteID }
            let currentNote = normalizeNewlines(original?.noteText ?? (row.noteID == nil
                ? (liveCue.notes.first?.noteText ?? liveCue.translatorNote) : ""))
            let importedNote = normalizeNewlines(row.translatorNote)
            let noteEdited = row.hasTranslatorNoteColumn && importedNote != currentNote && textHash(importedNote) != row.noteHash
            let noteConflict = noteEdited && (textHash(currentNote) != row.noteHash ||
                (row.noteID != nil && original?.visibility != row.visibility))
            var change: SpreadsheetNoteChange?
            if noteEdited {
                change = SpreadsheetNoteChange(currentNote: currentNote, importedNote: importedNote)
                change?.noteID = row.noteID ?? liveCue.notes.first?.id
                change?.visibility = original?.visibility ?? row.visibility
            }

            let textEdited = importedText != currentText && importedText != baselineText
            let textLocked = textEdited && !liveCue.locks.canMutateText
            let textConflict = row.baselineHash.isEmpty ? currentText != baselineText : textHash(currentText) != row.baselineHash
            let proposed = textEdited && !textLocked ? importedText : currentText
            if textLocked { lockedCount += 1 }
            let status: SpreadsheetImportRowStatus
            if noteConflict || (proposed != currentText && textConflict) {
                staleCount += 1
                status = .staleConflict(currentText: currentText, baselineText: baselineText, importedText: proposed, noteChange: change)
            } else if proposed != currentText || change != nil {
                cleanCount += 1
                status = .cleanUpdate(currentText: currentText, importedText: proposed, noteChange: change)
            } else if textLocked {
                status = .lockedSkipped(locks: liveCue.locks, importedText: importedText)
            } else {
                unchangedCount += 1
                status = .unchanged
            }
            results.append(SpreadsheetImportRow(
                id: "\(cueID)-\(row.rowNumber)", cueID: cueID, cueIndex: liveCue.index, startMs: liveCue.startMs,
                endMs: liveCue.endMs, rowNumber: row.rowNumber, status: status
            ))
        }

        var plan = SpreadsheetImportPlan(
            format: format,
            rows: results,
            cleanUpdateCount: cleanCount,
            staleConflictCount: staleCount,
            skippedLockedCount: lockedCount,
            unchangedCount: unchangedCount,
            unknownCueCount: unknownCount
        )
        plan.expectedCues = cuesByID
        return plan
    }

    /// Bridges approved rows from `plan` into `CheckpointDiffEngine.diff` (Before → After) and builds a
    /// `SpreadsheetApplyPlan` that respects `CueLockFlags` and applies in one atomic `⌘Z` step.
    public static func buildApplyPlan(
        plan: SpreadsheetImportPlan,
        currentSnapshots: [CheckpointCueSnapshot],
        locksByCueID: [UUID: CueLockFlags],
        resolutions: [UUID: SpreadsheetConflictResolution] = [:],
        includedCueIDs: Set<UUID>? = nil
    ) -> SpreadsheetApplyPlan {
        var textUpdates: [UUID: String] = [:]
        var noteUpdates: [SpreadsheetNoteUpdate] = []
        var extraSkippedLocked = 0

        for row in plan.rows {
            guard let cueID = row.cueID else { continue }
            if let includedCueIDs, !includedCueIDs.contains(cueID) { continue }
            let locks = locksByCueID[cueID] ?? []

            switch row.status {
            case .cleanUpdate(let currentText, let importedText, let noteChange):
                if importedText != currentText {
                    if locks.canMutateText {
                        textUpdates[cueID] = importedText
                    } else {
                        extraSkippedLocked += 1
                    }
                }
                if let noteChange {
                    var update = SpreadsheetNoteUpdate(cueID: cueID, startMs: row.startMs, endMs: row.endMs,
                                                      previousNote: noteChange.currentNote, updatedNote: noteChange.importedNote)
                    update.noteID = noteChange.noteID
                    update.visibility = noteChange.visibility
                    noteUpdates.append(update)
                }

            case .staleConflict(let currentText, _, let importedText, let noteChange):
                let decision = resolutions[cueID] ?? .keepCurrent
                if decision == .useImported {
                    if importedText != currentText {
                        if locks.canMutateText {
                            textUpdates[cueID] = importedText
                        } else {
                            extraSkippedLocked += 1
                        }
                    }
                    if let noteChange {
                        var update = SpreadsheetNoteUpdate(cueID: cueID, startMs: row.startMs, endMs: row.endMs,
                                                          previousNote: noteChange.currentNote, updatedNote: noteChange.importedNote)
                        update.noteID = noteChange.noteID
                        update.visibility = noteChange.visibility
                        noteUpdates.append(update)
                    }
                }

            case .unchanged, .lockedSkipped, .unknownCueID:
                break
            }
        }

        // A refreshed preview must not silently adopt a new baseline for a previously approved edit.
        let current = Dictionary(currentSnapshots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let affected = Set(textUpdates.keys).union(noteUpdates.map(\.cueID))
        let stale = affected.filter { id in
            guard let expected = plan.expectedCues[id] else { return false }
            guard let snapshot = current[id] else { return true }
            return snapshot.text != expected.currentText || snapshot.startMs != expected.startMs ||
                snapshot.endMs != expected.endMs
        }
        for id in stale { textUpdates[id] = nil }
        noteUpdates.removeAll { stale.contains($0.cueID) }

        let proposedSnapshots: [CheckpointCueSnapshot] = currentSnapshots.map { snapshot in
            guard let newText = textUpdates[snapshot.id] else { return snapshot }
            var copy = snapshot
            copy.text = newText
            copy.textModified = true
            return copy
        }

        let diff = CheckpointDiffEngine.diff(
            baseline: currentSnapshots,
            current: proposedSnapshots,
            options: CheckpointDiffOptions(matchByTime: false, compareStyleProfiles: false)
        )

        var apply = SpreadsheetApplyPlan(
            diff: diff,
            textUpdatesByCueID: textUpdates,
            noteUpdates: noteUpdates,
            skippedLockedCount: plan.skippedLockedCount + extraSkippedLocked
        )
        apply.skippedStaleCount = stale.count
        apply.expectedCues = plan.expectedCues.filter { affected.contains($0.key) && !stale.contains($0.key) }
        return apply
    }

    // MARK: - CSV Codec (RFC 4180)

    private static func escapeCSVField(_ field: String) -> String {
        let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func parseCSVTable(data: Data) throws -> [[String]] {
        var bytes = data
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }
        guard !bytes.isEmpty else { throw SpreadsheetRoundTripError.emptyFile }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw SpreadsheetRoundTripError.invalidCSV("file is not valid UTF-8")
        }

        var rows: [[String]] = []
        var currentRow: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        let scalars = text.unicodeScalars
        var idx = scalars.startIndex

        while idx < scalars.endIndex {
            let ch = scalars[idx]
            if inQuotes {
                if ch == "\"" {
                    let next = scalars.index(after: idx)
                    if next < scalars.endIndex, scalars[next] == "\"" {
                        field.append("\"")
                        idx = scalars.index(after: next)
                    } else {
                        inQuotes = false
                        idx = next
                    }
                } else {
                    field.append(ch)
                    idx = scalars.index(after: idx)
                }
            } else {
                switch ch {
                case "\"":
                    if field.isEmpty {
                        inQuotes = true
                    } else {
                        field.append(ch)
                    }
                    idx = scalars.index(after: idx)
                case ",":
                    currentRow.append(String(field))
                    field = String.UnicodeScalarView()
                    idx = scalars.index(after: idx)
                case "\r":
                    currentRow.append(String(field))
                    field = String.UnicodeScalarView()
                    rows.append(currentRow)
                    currentRow = []
                    let next = scalars.index(after: idx)
                    if next < scalars.endIndex, scalars[next] == "\n" {
                        idx = scalars.index(after: next)
                    } else {
                        idx = next
                    }
                case "\n":
                    currentRow.append(String(field))
                    field = String.UnicodeScalarView()
                    rows.append(currentRow)
                    currentRow = []
                    idx = scalars.index(after: idx)
                default:
                    field.append(ch)
                    idx = scalars.index(after: idx)
                }
            }
        }

        if inQuotes {
            throw SpreadsheetRoundTripError.invalidCSV("unterminated quoted field")
        }
        if !field.isEmpty || !currentRow.isEmpty {
            currentRow.append(String(field))
            rows.append(currentRow)
        }
        return rows
    }

    // MARK: - Pure-Swift OOXML (.xlsx) Codec

    private static func encodeXLSXTable(_ table: [[String]], worksheetName: String) throws -> Data {
        var sheetXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <sheetData>
        """
        for (rowOffset, row) in table.enumerated() {
            let rowNum = rowOffset + 1
            sheetXML += "<row r=\"\(rowNum)\">"
            for (colOffset, value) in row.enumerated() {
                let ref = "\(columnLetters(for: colOffset))\(rowNum)"
                let literal = escapeXML(stripIllegalXMLChars(value))
                sheetXML += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(literal)</t></is></c>"
            }
            sheetXML += "</row>"
        }
        sheetXML += "</sheetData></worksheet>"

        let safeSheetName = sanitizeWorksheetName(worksheetName)

        let contentTypesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
          <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        </Types>
        """

        let rootRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """

        let workbookXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>
            <sheet name="\(escapeXML(safeSheetName))" sheetId="1" r:id="rId1"/>
          </sheets>
        </workbook>
        """

        let workbookRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
          <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """

        let stylesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
          <fills count="1"><fill><patternFill patternType="none"/></fill></fills>
          <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
          <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
          <cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>
        </styleSheet>
        """

        let entries: [SafeZipEntry] = [
            SafeZipEntry(path: "[Content_Types].xml", data: Data(contentTypesXML.utf8)),
            SafeZipEntry(path: "_rels/.rels", data: Data(rootRelsXML.utf8)),
            SafeZipEntry(path: "xl/workbook.xml", data: Data(workbookXML.utf8)),
            SafeZipEntry(path: "xl/_rels/workbook.xml.rels", data: Data(workbookRelsXML.utf8)),
            SafeZipEntry(path: "xl/styles.xml", data: Data(stylesXML.utf8)),
            SafeZipEntry(path: "xl/worksheets/sheet1.xml", data: Data(sheetXML.utf8)),
        ]
        return try SafeZipArchive.encode(entries: entries)
    }

    static func parseXLSXTable(data: Data, limits: SafeZipLimits = .default) throws -> [[String]] {
        let entries = try SafeZipArchive.decode(data: data, limits: limits)
        let map = SafeZipArchive.entryMap(from: entries)

        // Resolve first worksheet path via xl/workbook.xml + xl/_rels/workbook.xml.rels if present,
        // falling back to xl/worksheets/sheet1.xml.
        let worksheetPath = resolveFirstWorksheetPath(in: map) ?? "xl/worksheets/sheet1.xml"
        guard let sheetData = map[worksheetPath] else {
            throw SpreadsheetRoundTripError.invalidXLSX("missing worksheet '\(worksheetPath)'")
        }

        let sharedStrings: [String]
        if let sstData = map["xl/sharedStrings.xml"] {
            sharedStrings = try parseSharedStringsXML(data: sstData)
        } else {
            sharedStrings = []
        }

        return try parseWorksheetXML(data: sheetData, sharedStrings: sharedStrings)
    }

    private static func resolveFirstWorksheetPath(in map: [String: Data]) -> String? {
        guard let wbData = map["xl/workbook.xml"],
              let relsData = map["xl/_rels/workbook.xml.rels"]
        else { return nil }

        let wbDelegate = WorkbookSheetParserDelegate()
        let wbParser = XMLParser(data: wbData)
        wbParser.delegate = wbDelegate
        guard wbParser.parse(), let firstRelID = wbDelegate.firstSheetRelID else { return nil }

        let relsDelegate = WorkbookRelsParserDelegate()
        let relsParser = XMLParser(data: relsData)
        relsParser.delegate = relsDelegate
        guard relsParser.parse(), let rawTarget = relsDelegate.targetsByID[firstRelID] else { return nil }

        let cleaned = rawTarget.hasPrefix("/") ? String(rawTarget.dropFirst()) : (rawTarget.hasPrefix("xl/") ? rawTarget : "xl/\(rawTarget)")
        guard (try? SafeZipArchive.validateEntryPath(cleaned)) != nil else { return nil }
        return cleaned
    }

    private static func parseSharedStringsXML(data: Data) throws -> [String] {
        let delegate = SharedStringsParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SpreadsheetRoundTripError.invalidXLSX(parser.parserError?.localizedDescription ?? "sharedStrings.xml parse error")
        }
        return delegate.strings
    }

    private static func parseWorksheetXML(data: Data, sharedStrings: [String]) throws -> [[String]] {
        let delegate = WorksheetParserDelegate(sharedStrings: sharedStrings)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SpreadsheetRoundTripError.invalidXLSX(parser.parserError?.localizedDescription ?? "worksheet XML parse error")
        }
        return delegate.rows
    }

    // MARK: - Row Mapping

    private static func mapTableToRows(_ table: [[String]], csv: Bool) throws -> [SpreadsheetParsedRow] {
        guard let headerRow = table.first, !headerRow.isEmpty else {
            throw SpreadsheetRoundTripError.emptyFile
        }
        var colIndex: [String: Int] = [:]
        for (i, rawHeader) in headerRow.enumerated() {
            let key = rawHeader.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty, colIndex[key] == nil {
                colIndex[key] = i
            }
        }

        let required = ["cue_id", "translated_text"]
        let missing = required.filter { colIndex[$0] == nil }
        guard missing.isEmpty else {
            throw SpreadsheetRoundTripError.missingRequiredColumns(missing)
        }

        func cell(_ row: [String], _ key: String) -> String {
            guard let idx = colIndex[key], idx < row.count else { return "" }
            let value = row[idx]
            if csv, value.first == "'", let version = colIndex["mls_csv_v1"], version < row.count {
                let raw = String(value.dropFirst())
                if needsEscape(raw), row[version].split(separator: "|").contains(Substring(key + "=" + textHash(raw))) {
                    return raw
                }
            }
            return value
        }

        let hasNoteColumn = colIndex["translator_note"] != nil
        var parsed: [SpreadsheetParsedRow] = []
        parsed.reserveCapacity(max(0, table.count - 1))

        for (offset, row) in table.dropFirst().enumerated() {
            let rowNumber = offset + 2
            let allBlank = row.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if allBlank { continue }

            let rawID = cell(row, "cue_id").trimmingCharacters(in: .whitespacesAndNewlines)
            let cueID = UUID(uuidString: rawID)
            let index = Int(cell(row, "index").trimmingCharacters(in: .whitespacesAndNewlines))
            let isTypesetRaw = cell(row, "is_typeset").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isTypeset: Bool? = switch isTypesetRaw {
            case "true", "1", "yes": true
            case "false", "0", "no": false
            default: nil
            }
            let baselineText = cell(row, "baseline_text")
            let translatedText = cell(row, "translated_text")

            parsed.append(
                SpreadsheetParsedRow(
                    rowNumber: rowNumber,
                    rawCueID: rawID,
                    cueID: cueID,
                    index: index,
                    startTime: cell(row, "start_time"),
                    endTime: cell(row, "end_time"),
                    speaker: cell(row, "speaker"),
                    style: cell(row, "style"),
                    isTypeset: isTypeset,
                    sourceText: cell(row, "source_text"),
                    baselineText: baselineText,
                    baselineHash: cell(row, "baseline_hash"),
                    translatedText: translatedText,
                    translatorNote: hasNoteColumn ? cell(row, "translator_note") : "",
                    locksRaw: cell(row, "locks"),
                    hasTranslatorNoteColumn: hasNoteColumn
                )
            )
            parsed[parsed.count - 1].noteID = UUID(uuidString: cell(row, "note_id"))
            parsed[parsed.count - 1].noteHash = cell(row, "note_baseline_hash")
            if let visibility = TranslatorNoteVisibility(rawValue: cell(row, "note_visibility")), visibility != .hiddenInternal {
                parsed[parsed.count - 1].visibility = visibility
            }
        }

        return parsed
    }

    // MARK: - Formatting & Sanitization Helpers

    private static func normalizeNewlines(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func needsEscape(_ text: String) -> Bool {
        if let first = text.utf8.first, [9, 10, 13].contains(first) { return true }
        guard let first = text.drop(while: { $0.isWhitespace }).first else { return false }
        return "=+-@".contains(first)
    }

    static func columnLetters(for zeroBasedIndex: Int) -> String {
        var n = zeroBasedIndex + 1
        var letters = ""
        while n > 0 {
            let rem = (n - 1) % 26
            letters.insert(Character(UnicodeScalar(65 + rem)!), at: letters.startIndex)
            n = (n - 1) / 26
        }
        return letters
    }

    static func columnIndex(fromCellReference ref: String) -> Int? {
        var column = 0
        var digits = false
        for byte in ref.utf8 {
            if (48...57).contains(byte) { digits = true; continue }
            let letter = byte & 0xDF
            guard !digits, (65...90).contains(letter) else { return nil }
            let (scaled, overflow) = column.multipliedReportingOverflow(by: 26)
            let (next, carry) = scaled.addingReportingOverflow(Int(letter) - 64)
            guard !overflow, !carry, next <= 16_384 else { return nil }
            column = next
        }
        return column > 0 && digits ? column - 1 : nil
    }

    private static func stripIllegalXMLChars(_ value: String) -> String {
        let scalars = value.unicodeScalars.filter { s in
            let v = s.value
            return v == 0x9 || v == 0xA || v == 0xD
                || (v >= 0x20 && v <= 0xD7FF)
                || (v >= 0xE000 && v <= 0xFFFD)
                || (v >= 0x10000 && v <= 0x10FFFF)
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func escapeXML(_ value: String) -> String {
        stripIllegalXMLChars(value)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func sanitizeWorksheetName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "[]:*?/\\").union(.controlCharacters)
        let filtered = raw.unicodeScalars.filter { !forbidden.contains($0) }
        let cleaned = String(String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespacesAndNewlines).prefix(31))
        return cleaned.isEmpty ? "Subtitles" : cleaned
    }
}

// MARK: - Synchronous XMLParser Delegates (OOXML)

private final class WorkbookSheetParserDelegate: NSObject, XMLParserDelegate {
    var firstSheetRelID: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if firstSheetRelID == nil, localName(elementName) == "sheet" {
            firstSheetRelID = attributeDict["r:id"] ?? attributeDict["id"]
        }
    }
}

private final class WorkbookRelsParserDelegate: NSObject, XMLParserDelegate {
    var targetsByID: [String: String] = [:]

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if localName(elementName) == "Relationship",
           let id = attributeDict["Id"],
           let target = attributeDict["Target"]
        {
            targetsByID[id] = target
        }
    }
}

private final class SharedStringsParserDelegate: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var bytes = 0
    private var inSI = false
    private var inT = false
    private var current = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = localName(elementName)
        if name == "si" {
            inSI = true
            current = ""
        } else if inSI && name == "t" {
            inT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSI && inT {
            bytes += string.utf8.count
            guard bytes <= 32 * 1024 * 1024 else { parser.abortParsing(); return }
            current += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = localName(elementName)
        if name == "t" {
            inT = false
        } else if name == "si" {
            guard strings.count < 500_000 else { parser.abortParsing(); return }
            strings.append(current)
            inSI = false
            inT = false
            current = ""
        }
    }
}

private final class WorksheetParserDelegate: NSObject, XMLParserDelegate {
    let sharedStrings: [String]
    var rows: [[String]] = []

    private var inRow = false
    private var currentRowCells: [Int: String] = [:]
    private var nextColumnIndex = 0
    private var selected: [Int] = []
    private var rowCount = 0
    private var cellCount = 0
    private var bytes = 0

    private var inCell = false
    private var cellColumnIndex = 0
    private var cellType = ""
    private var inValue = false
    private var inInlineString = false
    private var inText = false
    private var cellBuffer = ""

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = localName(elementName)
        switch name {
        case "row":
            inRow = true
            currentRowCells = [:]
            nextColumnIndex = 0
            rowCount += 1
            guard rowCount <= 100_000, !Task.isCancelled else { parser.abortParsing(); return }
        case "c" where inRow:
            inCell = true
            cellType = attributeDict["t"] ?? ""
            cellCount += 1
            let column = attributeDict["r"].map { SpreadsheetRoundTripEngine.columnIndex(fromCellReference: $0) }
            guard cellCount <= 1_000_000, let index = column ?? nextColumnIndex, index < 16_384 else {
                parser.abortParsing()
                return
            }
            cellColumnIndex = index
            nextColumnIndex = index + 1
            cellBuffer = ""
            inValue = false
            inInlineString = false
            inText = false
        case "v" where inCell:
            inValue = true
        case "is" where inCell:
            inInlineString = true
        case "t" where inCell && inInlineString:
            inText = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inCell && (inValue || (inInlineString && inText)) {
            guard cellBuffer.utf8.count + string.utf8.count <= 1_048_576 else { parser.abortParsing(); return }
            cellBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = localName(elementName)
        switch name {
        case "v":
            inValue = false
        case "t":
            inText = false
        case "is":
            inInlineString = false
        case "c" where inCell:
            let resolved: String
            if cellType == "s",
               let idx = Int(cellBuffer.trimmingCharacters(in: .whitespacesAndNewlines)),
               sharedStrings.indices.contains(idx)
            {
                resolved = sharedStrings[idx]
            } else if cellType == "b" {
                resolved = cellBuffer.trimmingCharacters(in: .whitespacesAndNewlines) == "1" ? "true" : "false"
            } else {
                resolved = cellBuffer
            }
            bytes += resolved.utf8.count
            guard bytes <= 32 * 1024 * 1024 else { parser.abortParsing(); return }
            currentRowCells[cellColumnIndex] = resolved
            inCell = false
            cellBuffer = ""
        case "row" where inRow:
            if rows.isEmpty {
                var seen = Set<String>()
                selected = currentRowCells.keys.sorted().filter { index in
                    let key = (currentRowCells[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return SpreadsheetRoundTripEngine.columns.contains(key) && seen.insert(key).inserted
                }
            }
            if !currentRowCells.isEmpty {
                rows.append(selected.map { currentRowCells[$0] ?? "" })
            }
            inRow = false
        default:
            break
        }
    }
}

private func localName(_ elementName: String) -> String {
    if let colon = elementName.lastIndex(of: ":") {
        return String(elementName[elementName.index(after: colon)...])
    }
    return elementName
}
