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
    /// spreadsheet formula injection in untrusted viewers. Off by default so `- Speaker` lines round-trip verbatim.
    public var neutralizeFormulas: Bool
    /// Worksheet tab name for `.xlsx` exports.
    public var worksheetName: String

    public static let `default` = SpreadsheetExportOptions()

    public init(
        includeUTF8BOM: Bool = true,
        neutralizeFormulas: Bool = false,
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
        "locks",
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
            let row: [String] = [
                cue.id.uuidString,
                "\(cue.index)",
                formatTimestamp(cue.startMs),
                formatTimestamp(cue.endMs),
                maybeNeutralize(cue.speaker, enabled: options.neutralizeFormulas),
                maybeNeutralize(cue.style, enabled: options.neutralizeFormulas),
                cue.isTypeset ? "true" : "false",
                maybeNeutralize(normalizeNewlines(cue.sourceText), enabled: options.neutralizeFormulas),
                maybeNeutralize(baseline, enabled: options.neutralizeFormulas),
                hash,
                maybeNeutralize(baseline, enabled: options.neutralizeFormulas),
                maybeNeutralize(normalizeNewlines(cue.translatorNote), enabled: options.neutralizeFormulas),
                formatLocks(cue.locks),
            ]
            rows.append(row)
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
        let table = buildTable(cues: cues, options: options)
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
        return try mapTableToRows(table)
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

            let currentNote = normalizeNewlines(liveCue.translatorNote)
            let importedNote = normalizeNewlines(row.translatorNote)
            let noteChange: SpreadsheetNoteChange? = (row.hasTranslatorNoteColumn && importedNote != currentNote)
                ? SpreadsheetNoteChange(currentNote: currentNote, importedNote: importedNote)
                : nil

            let textDiffersFromCurrent = importedText != currentText
            let textDiffersFromBaseline = importedText != baselineText

            // Respect CueLockFlags.text strictly whenever text would change.
            if textDiffersFromCurrent && textDiffersFromBaseline && !liveCue.locks.canMutateText {
                lockedCount += 1
                results.append(
                    SpreadsheetImportRow(
                        id: cueID.uuidString,
                        cueID: cueID,
                        cueIndex: liveCue.index,
                        startMs: liveCue.startMs,
                        endMs: liveCue.endMs,
                        rowNumber: row.rowNumber,
                        status: .lockedSkipped(locks: liveCue.locks, importedText: importedText)
                    )
                )
                continue
            }

            // Did the live cue stay identical to the baseline exported in the spreadsheet?
            let baselineMatchesLive: Bool = {
                if !row.baselineHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let expected = row.baselineHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return textHash(currentText) == expected
                }
                return currentText == baselineText
            }()

            if !textDiffersFromCurrent {
                // Text matches current live episode. Check if only the translator note changed.
                if let noteChange {
                    cleanCount += 1
                    results.append(
                        SpreadsheetImportRow(
                            id: cueID.uuidString,
                            cueID: cueID,
                            cueIndex: liveCue.index,
                            startMs: liveCue.startMs,
                            endMs: liveCue.endMs,
                            rowNumber: row.rowNumber,
                            status: .cleanUpdate(currentText: currentText, importedText: currentText, noteChange: noteChange)
                        )
                    )
                } else {
                    unchangedCount += 1
                    results.append(
                        SpreadsheetImportRow(
                            id: cueID.uuidString,
                            cueID: cueID,
                            cueIndex: liveCue.index,
                            startMs: liveCue.startMs,
                            endMs: liveCue.endMs,
                            rowNumber: row.rowNumber,
                            status: .unchanged
                        )
                    )
                }
                continue
            }

            if !textDiffersFromBaseline {
                // Translator did not edit this row's translated_text; do NOT overwrite a newer MLS edit.
                if let noteChange {
                    cleanCount += 1
                    results.append(
                        SpreadsheetImportRow(
                            id: cueID.uuidString,
                            cueID: cueID,
                            cueIndex: liveCue.index,
                            startMs: liveCue.startMs,
                            endMs: liveCue.endMs,
                            rowNumber: row.rowNumber,
                            status: .cleanUpdate(currentText: currentText, importedText: currentText, noteChange: noteChange)
                        )
                    )
                } else {
                    unchangedCount += 1
                    results.append(
                        SpreadsheetImportRow(
                            id: cueID.uuidString,
                            cueID: cueID,
                            cueIndex: liveCue.index,
                            startMs: liveCue.startMs,
                            endMs: liveCue.endMs,
                            rowNumber: row.rowNumber,
                            status: .unchanged
                        )
                    )
                }
                continue
            }

            if baselineMatchesLive {
                cleanCount += 1
                results.append(
                    SpreadsheetImportRow(
                        id: cueID.uuidString,
                        cueID: cueID,
                        cueIndex: liveCue.index,
                        startMs: liveCue.startMs,
                        endMs: liveCue.endMs,
                        rowNumber: row.rowNumber,
                        status: .cleanUpdate(currentText: currentText, importedText: importedText, noteChange: noteChange)
                    )
                )
            } else {
                staleCount += 1
                results.append(
                    SpreadsheetImportRow(
                        id: cueID.uuidString,
                        cueID: cueID,
                        cueIndex: liveCue.index,
                        startMs: liveCue.startMs,
                        endMs: liveCue.endMs,
                        rowNumber: row.rowNumber,
                        status: .staleConflict(
                            currentText: currentText,
                            baselineText: baselineText,
                            importedText: importedText,
                            noteChange: noteChange
                        )
                    )
                )
            }
        }

        return SpreadsheetImportPlan(
            format: format,
            rows: results,
            cleanUpdateCount: cleanCount,
            staleConflictCount: staleCount,
            skippedLockedCount: lockedCount,
            unchangedCount: unchangedCount,
            unknownCueCount: unknownCount
        )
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
                    noteUpdates.append(
                        SpreadsheetNoteUpdate(
                            cueID: cueID,
                            startMs: row.startMs,
                            endMs: row.endMs,
                            previousNote: noteChange.currentNote,
                            updatedNote: noteChange.importedNote
                        )
                    )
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
                        noteUpdates.append(
                            SpreadsheetNoteUpdate(
                                cueID: cueID,
                                startMs: row.startMs,
                                endMs: row.endMs,
                                previousNote: noteChange.currentNote,
                                updatedNote: noteChange.importedNote
                            )
                        )
                    }
                }

            case .unchanged, .lockedSkipped, .unknownCueID:
                break
            }
        }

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

        return SpreadsheetApplyPlan(
            diff: diff,
            textUpdatesByCueID: textUpdates,
            noteUpdates: noteUpdates,
            skippedLockedCount: plan.skippedLockedCount + extraSkippedLocked
        )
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
        var sharedStrings: [String] = []
        var sharedIndexByString: [String: Int] = [:]

        func intern(_ value: String) -> Int {
            let cleaned = stripIllegalXMLChars(value)
            if let existing = sharedIndexByString[cleaned] {
                return existing
            }
            let idx = sharedStrings.count
            sharedStrings.append(cleaned)
            sharedIndexByString[cleaned] = idx
            return idx
        }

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
                let stringIndex = intern(value)
                sheetXML += "<c r=\"\(ref)\" t=\"s\"><v>\(stringIndex)</v></c>"
            }
            sheetXML += "</row>"
        }
        sheetXML += "</sheetData></worksheet>"

        var sstXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="\(sharedStrings.count)" uniqueCount="\(sharedStrings.count)">
        """
        for str in sharedStrings {
            sstXML += "<si><t xml:space=\"preserve\">\(escapeXML(str))</t></si>"
        }
        sstXML += "</sst>"

        let safeSheetName = sanitizeWorksheetName(worksheetName)

        let contentTypesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
          <Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>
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
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>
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
            SafeZipEntry(path: "xl/sharedStrings.xml", data: Data(sstXML.utf8)),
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

    private static func mapTableToRows(_ table: [[String]]) throws -> [SpreadsheetParsedRow] {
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
            return row[idx]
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
        }

        return parsed
    }

    // MARK: - Formatting & Sanitization Helpers

    private static func normalizeNewlines(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func maybeNeutralize(_ text: String, enabled: Bool) -> String {
        guard enabled, let first = text.first else { return text }
        if first == "=" || first == "+" || first == "-" || first == "@" || first == "\t" || first == "\r" {
            return "'" + text
        }
        return text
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
        var result = 0
        var foundLetter = false
        for scalar in ref.unicodeScalars {
            if scalar.value >= 65 && scalar.value <= 90 {
                foundLetter = true
                result = result * 26 + Int(scalar.value - 64)
            } else if scalar.value >= 97 && scalar.value <= 122 {
                foundLetter = true
                result = result * 26 + Int(scalar.value - 96)
            } else {
                break
            }
        }
        return foundLetter ? (result - 1) : nil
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
    private var maxColumnIndex = -1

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
            maxColumnIndex = -1
        case "c" where inRow:
            inCell = true
            cellType = attributeDict["t"] ?? ""
            if let ref = attributeDict["r"], let col = SpreadsheetRoundTripEngine.columnIndex(fromCellReference: ref) {
                cellColumnIndex = col
            } else {
                cellColumnIndex = nextColumnIndex
            }
            nextColumnIndex = cellColumnIndex + 1
            if cellColumnIndex > maxColumnIndex { maxColumnIndex = cellColumnIndex }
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
            currentRowCells[cellColumnIndex] = resolved
            inCell = false
            cellBuffer = ""
        case "row" where inRow:
            if maxColumnIndex >= 0 {
                var row = Array(repeating: "", count: maxColumnIndex + 1)
                for (col, val) in currentRowCells where col >= 0 && col < row.count {
                    row[col] = val
                }
                rows.append(row)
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
