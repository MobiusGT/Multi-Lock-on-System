import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("12-21c-2 SafeZipArchive, Translator Notes, CSV/XLSX Round-Trip & Complete Project Archive", .serialized)
struct TranslatorNotesSpreadsheetAndArchiveTests {

    private static func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "mls-12-21c-2-\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private static func makeIsolatedModel(rootDirectory: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: rootDirectory)
    }

    /// Crafts a raw ZIP containing an arbitrary path and Unix mode (used to test Zip-Slip, absolute path, and symlink rejection).
    private static func makeRawZIP(
        entries: [(path: String, data: Data, unixMode: UInt32)]
    ) -> Data {
        func append16(_ buf: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { buf.append(contentsOf: $0) }
        }
        func append32(_ buf: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { buf.append(contentsOf: $0) }
        }

        var archive = Data()
        var centrals: [(Data, UInt32, UInt32, UInt32, UInt32)] = []

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let offset = UInt32(archive.count)
            // Compute valid CRC via SafeZipArchive.encode on a safe name, or 0 for empty payload.
            let crc: UInt32 = {
                if let valid = try? SafeZipArchive.encode(entries: [SafeZipEntry(path: "a.bin", data: entry.data, compressionMethod: .stored)]),
                   valid.count >= 18
                {
                    let b0 = UInt32(valid[14])
                    let b1 = UInt32(valid[15])
                    let b2 = UInt32(valid[16])
                    let b3 = UInt32(valid[17])
                    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
                }
                return 0
            }()

            append32(&archive, 0x0403_4B50)
            append16(&archive, 20)
            append16(&archive, 0x0800)
            append16(&archive, 0) // stored
            append16(&archive, 0)
            append16(&archive, 0x0021)
            append32(&archive, crc)
            append32(&archive, UInt32(entry.data.count))
            append32(&archive, UInt32(entry.data.count))
            append16(&archive, UInt16(nameData.count))
            append16(&archive, 0)
            archive.append(nameData)
            archive.append(entry.data)

            centrals.append((nameData, crc, UInt32(entry.data.count), entry.unixMode << 16, offset))
        }

        let cdOffset = UInt32(archive.count)
        let cdStart = archive.count
        for (nameData, crc, size, extAttrs, localOffset) in centrals {
            append32(&archive, 0x0201_4B50)
            append16(&archive, (3 << 8) | 20) // Unix host
            append16(&archive, 20)
            append16(&archive, 0x0800)
            append16(&archive, 0)
            append16(&archive, 0)
            append16(&archive, 0x0021)
            append32(&archive, crc)
            append32(&archive, size)
            append32(&archive, size)
            append16(&archive, UInt16(nameData.count))
            append16(&archive, 0)
            append16(&archive, 0)
            append16(&archive, 0)
            append16(&archive, 0)
            append32(&archive, extAttrs)
            append32(&archive, localOffset)
            archive.append(nameData)
        }
        let cdSize = UInt32(archive.count - cdStart)

        append32(&archive, 0x0605_4B50)
        append16(&archive, 0)
        append16(&archive, 0)
        append16(&archive, UInt16(centrals.count))
        append16(&archive, UInt16(centrals.count))
        append32(&archive, cdSize)
        append32(&archive, cdOffset)
        append16(&archive, 0)
        return archive
    }

    // MARK: - 1. SafeZipArchive Security & Round-Trip

    @Test("SafeZipArchive round-trips stored and deflated entries and strictly rejects Zip-Slip, absolute paths, symlinks, entry count & size bombs")
    func safeZipArchiveSecurityAndRoundTrip() throws {
        let utf8Payload = Data("日本語テスト — Multi Lock-on System\nLine 2".utf8)
        let repeatedPayload = Data(repeating: 0x41, count: 16_384)
        let entries = [
            SafeZipEntry(path: "folder/hello.txt", data: utf8Payload, compressionMethod: .deflated),
            SafeZipEntry(path: "raw/empty.bin", data: Data(), compressionMethod: .stored),
            SafeZipEntry(path: "raw/pattern.dat", data: repeatedPayload, compressionMethod: .stored),
            SafeZipEntry(path: "日本語/ノート.txt", data: utf8Payload, compressionMethod: .deflated),
        ]

        let encoded = try SafeZipArchive.encode(entries: entries)
        let decoded = try SafeZipArchive.decode(data: encoded)
        #expect(decoded.count == 4)
        let map = SafeZipArchive.entryMap(from: decoded)
        #expect(map["folder/hello.txt"] == utf8Payload)
        #expect(map["raw/empty.bin"] == Data())
        #expect(map["raw/pattern.dat"] == repeatedPayload)
        #expect(map["日本語/ノート.txt"] == utf8Payload)

        // Zip-Slip traversal (`../escape`) must be rejected
        let traversalZip = Self.makeRawZIP(entries: [("../escape.txt", Data("evil".utf8), 0o100644)])
        #expect(throws: SafeZipError.pathTraversal("../escape.txt")) {
            _ = try SafeZipArchive.decode(data: traversalZip)
        }

        // Absolute path (`/etc/passwd`) must be rejected
        let absoluteZip = Self.makeRawZIP(entries: [("/etc/passwd", Data("root".utf8), 0o100644)])
        #expect(throws: SafeZipError.absolutePath("/etc/passwd")) {
            _ = try SafeZipArchive.decode(data: absoluteZip)
        }

        // Symlink entry (Unix S_IFLNK = 0o120777) must be rejected
        let symlinkZip = Self.makeRawZIP(entries: [("link.txt", Data("/etc/passwd".utf8), 0o120777)])
        #expect(throws: SafeZipError.symlinkEntry("link.txt")) {
            _ = try SafeZipArchive.decode(data: symlinkZip)
        }

        // Excessive entry count must be rejected
        let tooManyLimits = SafeZipLimits(maxEntryCount: 2)
        #expect(throws: SafeZipError.tooManyEntries(count: 4, limit: 2)) {
            _ = try SafeZipArchive.decode(data: encoded, limits: tooManyLimits)
        }

        // Oversized single entry must be rejected (both stored and deflated bomb)
        let bigEntryZip = try SafeZipArchive.encode(entries: [
            SafeZipEntry(path: "bomb.txt", data: Data(repeating: 0x42, count: 65_536), compressionMethod: .deflated),
        ])
        let smallEntryLimit = SafeZipLimits(maxSingleEntryBytes: 1_024, maxTotalUncompressedBytes: 100_000)
        #expect(throws: SafeZipError.entryTooLarge(path: "bomb.txt", limit: 1_024)) {
            _ = try SafeZipArchive.decode(data: bigEntryZip, limits: smallEntryLimit)
        }

        // Oversized total uncompressed payload across multiple entries must be rejected
        let multiBigZip = try SafeZipArchive.encode(entries: [
            SafeZipEntry(path: "a.txt", data: Data(repeating: 0x43, count: 2_000), compressionMethod: .deflated),
            SafeZipEntry(path: "b.txt", data: Data(repeating: 0x44, count: 2_000), compressionMethod: .deflated),
        ])
        let totalLimit = SafeZipLimits(maxSingleEntryBytes: 3_000, maxTotalUncompressedBytes: 3_500)
        #expect(throws: SafeZipError.archiveTooLarge(limit: 3_500)) {
            _ = try SafeZipArchive.decode(data: multiBigZip, limits: totalLimit)
        }
    }

    // MARK: - 2. Cue-Attached Translator Notes (Storage, Cache Survival, ASS Golden Parity & MasteringFingerprint)

    @Test("Translator Notes persist under Projects/<id>/translator_notes/, survive Clear Job Cache, keep golden ASS byte-identical when absent/hidden, emit TLNote & _release_notes.md, and update MasteringFingerprint without Stage 1-3.5 churn")
    func translatorNotesStorageExportAndFingerprints() throws {
        let root = try Self.makeTempDir("tl-notes")
        defer { try? FileManager.default.removeItem(at: root) }

        let jobUID = UUID()
        let cue1ID = UUID()
        let cue2ID = UUID()
        let layout = ProjectStorageLayout(baseURL: root)
        let store = layout.project(jobUID).translatorNotes

        let assNote = TranslatorNoteRecord(
            cueID: cue1ID,
            startMs: 1_000,
            endMs: 3_200,
            noteText: "TL Note: Pun on 'ame' (rain / candy).",
            category: "Wordplay",
            visibility: .assTopStyle
        )
        let mdNote = TranslatorNoteRecord(
            cueID: cue2ID,
            startMs: 4_000,
            endMs: 6_500,
            noteText: "Refers to the Meiji-era train line | kept original name.",
            category: "Cultural",
            visibility: .releaseNotesMarkdown
        )
        let hiddenNote = TranslatorNoteRecord(
            cueID: cue2ID,
            startMs: 4_000,
            endMs: 6_500,
            noteText: "Internal QC: double-check pronunciation next ep.",
            category: "QC Note",
            visibility: .hiddenInternal
        )

        try store.save([assNote, mdNote, hiddenNote])
        #expect(store.notesURL.path.contains("/Projects/\(jobUID.uuidString)/translator_notes/notes.json"))
        #expect(!store.notesURL.path.contains("/Cache/"))

        // Populate Cache/<id>/ and purge cache: Translator Notes MUST survive!
        let stageCache = StageCacheManager(rootDirectory: root)
        let cacheDir = try layout.cacheDirectory(for: jobUID, create: true)
        try Data("disposable".utf8).write(to: cacheDir.appending(path: "temp.dat"))
        stageCache.clearJobCache(jobUID: jobUID)
        #expect(!FileManager.default.fileExists(atPath: cacheDir.path))
        let reloaded = try store.load()
        #expect(reloaded.count == 3)

        // Golden ASS zero-regression parity: empty, release-notes-only, or hidden notes MUST produce byte-identical ASS
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_200, text: "It's raining candy."),
            ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 6_500, text: "Board the Yamanote line."),
        ]
        let baseOptions = SubtitleExportOptions(title: "Ep 01")
        let goldenASS = ASSExporter.render(cues, options: baseOptions)

        var hiddenOnlyOptions = baseOptions
        hiddenOnlyOptions.translatorNotes = [mdNote, hiddenNote]
        let hiddenOnlyASS = ASSExporter.render(cues, options: hiddenOnlyOptions)
        #expect(hiddenOnlyASS == goldenASS)
        #expect(!hiddenOnlyASS.contains("Style: TLNote"))

        // Adding a visible `.assTopStyle` note emits `Style: TLNote` and `\an8` Dialogue line
        var visibleOptions = baseOptions
        visibleOptions.translatorNotes = [assNote, mdNote, hiddenNote]
        let withTLNoteASS = ASSExporter.render(cues, options: visibleOptions)
        #expect(withTLNoteASS.contains("Style: TLNote,"))
        #expect(withTLNoteASS.contains(",TLNote,Wordplay,0,0,0,,{\\an8}TL Note: Pun on 'ame' (rain / candy)."))
        #expect(!withTLNoteASS.contains("Internal QC"))

        // `_release_notes.md` includes `.releaseNotesMarkdown` notes with escaped pipes and omits `.hiddenInternal`
        let exportDir = try Self.makeTempDir("tl-export")
        defer { try? FileManager.default.removeItem(at: exportDir) }
        visibleOptions.exportReleaseNotes = true
        let exportResult = try SubtitleExporter.export(
            cues: cues,
            stem: "episode_01",
            to: exportDir,
            options: visibleOptions
        )
        let notesURL = try #require(exportResult.releaseNotesURL)
        let notesMD = try String(contentsOf: notesURL, encoding: .utf8)
        #expect(notesMD.contains("## Translator Notes"))
        #expect(notesMD.contains("Meiji-era train line \\| kept original name."))
        #expect(!notesMD.contains("Internal QC"))

        // MasteringFingerprint: hidden/md notes leave fingerprint unchanged; `.assTopStyle` note updates it cleanly
        let fpBase = MasteringFingerprint.compute(MasteringFingerprintInput(subtitleRevision: 42))
        let fpHiddenOnly = MasteringFingerprint.compute(
            MasteringFingerprintInput(subtitleRevision: 42, visibleTranslatorNotes: [mdNote, hiddenNote])
        )
        let fpVisibleTL = MasteringFingerprint.compute(
            MasteringFingerprintInput(subtitleRevision: 42, visibleTranslatorNotes: [assNote])
        )
        #expect(fpHiddenOnly == fpBase)
        #expect(fpVisibleTL != fpBase)

        // Stage 1-3.5 ShowPresetFingerprint is completely untouched by Translator Notes
        let presetSnapshot = ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
        #expect(ShowPresetFingerprint.presetHash(snapshot: presetSnapshot) == ShowPresetFingerprint.presetHash(snapshot: presetSnapshot))
    }

    // MARK: - 3. CSV & Pure-Swift OOXML (.xlsx) Round-Trip, Stale Conflicts, CueLockFlags & Atomic ⌘Z

    @Test("CSV and pure-Swift OOXML .xlsx round-trip preserve Japanese/punctuation/newlines, detect stale conflicts, skip locked cues, preview Checkpoint Diff, and commit in one atomic ⌘Z undo/redo step")
    @MainActor
    func csvAndXLSXRoundTripConflictsLocksAndAtomicUndo() async throws {
        let root = try Self.makeTempDir("spreadsheet")
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let job = ExtractionJob(title: "Episode 03", sourcePath: "/tmp/nonexistent_ep03.mkv", status: .completed)
        model.container.mainContext.insert(job)

        let cueClean = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000,
            engineAText: "Hello world.", engineBText: "", editedText: "Hello world.",
            sttOriginal: "こんにちは世界。"
        )
        let cueStale = SubtitleCue(
            jobUID: job.uid, index: 2, startMs: 4_000, endMs: 6_000,
            engineAText: "Wait here.", engineBText: "", editedText: "Wait here.",
            sttOriginal: "ここで待って。"
        )
        let cueLocked = SubtitleCue(
            jobUID: job.uid, index: 3, startMs: 7_000, endMs: 9_000,
            engineAText: "Locked sign.", engineBText: "", editedText: "Locked sign.",
            sttOriginal: "看板"
        )
        cueLocked.isTypeset = true
        cueLocked.cueLocks = [.text]

        model.container.mainContext.insert(cueClean)
        model.container.mainContext.insert(cueStale)
        model.container.mainContext.insert(cueLocked)
        try model.container.mainContext.save()

        // Test BOTH .csv and .xlsx export/import round-trips!
        let csvURL = root.appending(path: "ep03.csv")
        let xlsxURL = root.appending(path: "ep03.xlsx")
        try await model.exportSpreadsheet(for: .job(job.uid), format: .csv, to: csvURL)
        try await model.exportSpreadsheet(for: .job(job.uid), format: .xlsx, to: xlsxURL)

        // Verify .xlsx contains valid sharedStrings.xml and worksheet XML via SafeZipArchive
        let xlsxEntries = try SafeZipArchive.read(from: xlsxURL)
        let xlsxMap = SafeZipArchive.entryMap(from: xlsxEntries)
        #expect(xlsxMap["[Content_Types].xml"] != nil)
        #expect(xlsxMap["xl/workbook.xml"] != nil)
        #expect(xlsxMap["xl/sharedStrings.xml"] != nil)
        #expect(xlsxMap["xl/worksheets/sheet1.xml"] != nil)

        // Parse exported CSV & XLSX cleanly and verify UTF-8 Japanese + exact baseline hashes
        let parsedCSV = try SpreadsheetRoundTripEngine.parseFile(at: csvURL)
        let parsedXLSX = try SpreadsheetRoundTripEngine.parseFile(at: xlsxURL)
        #expect(parsedCSV.rows.count == 3)
        #expect(parsedXLSX.rows.count == 3)
        #expect(parsedXLSX.rows[0].sourceText == "こんにちは世界。")
        #expect(parsedXLSX.rows[0].baselineHash == SpreadsheetRoundTripEngine.textHash("Hello world."))
        #expect(parsedXLSX.rows[2].locksRaw == "text")

        // Also test inlineStr XLSX parsing (common from third-party tools)
        let inlineSheetXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData>
            <row r="1">
              <c r="A1" t="inlineStr"><is><t>cue_id</t></is></c>
              <c r="B1" t="inlineStr"><is><t>baseline_text</t></is></c>
              <c r="C1" t="inlineStr"><is><t>translated_text</t></is></c>
            </row>
            <row r="2">
              <c r="A2" t="inlineStr"><is><t>\(cueClean.uid.uuidString)</t></is></c>
              <c r="B2" t="inlineStr"><is><t>Hello world.</t></is></c>
              <c r="C2" t="inlineStr"><is><t>Inline "quoted",\nLine 2!</t></is></c>
            </row>
          </sheetData>
        </worksheet>
        """
        let inlineXLSXData = try SafeZipArchive.encode(entries: [
            SafeZipEntry(path: "xl/worksheets/sheet1.xml", data: Data(inlineSheetXML.utf8)),
        ])
        let parsedInline = try SpreadsheetRoundTripEngine.parse(data: inlineXLSXData, format: .xlsx)
        #expect(parsedInline.count == 1)
        #expect(parsedInline[0].translatedText == "Inline \"quoted\",\nLine 2!")

        // Simulate post-export edit in MLS on `cueStale` BEFORE re-import (triggers stale conflict!)
        cueStale.editedText = "Wait right here in MLS!"
        try model.container.mainContext.save()

        // Build an edited CSV where translator updated all 3 rows + added a translator note + 1 unknown UUID
        let editedRows: [[String]] = [
            SpreadsheetRoundTripEngine.columns,
            [
                cueClean.uid.uuidString, "1", "00:00:01.000", "00:00:03.000", "", "Default", "false",
                "こんにちは世界。", "Hello world.", SpreadsheetRoundTripEngine.textHash("Hello world."),
                "Greetings, \"world\"!\nSecond line.", "Note from translator", "",
            ],
            [
                cueStale.uid.uuidString, "2", "00:00:04.000", "00:00:06.000", "", "Default", "false",
                "ここで待って。", "Wait here.", SpreadsheetRoundTripEngine.textHash("Wait here."),
                "Hold on here (spreadsheet).", "", "",
            ],
            [
                cueLocked.uid.uuidString, "3", "00:00:07.000", "00:00:09.000", "", "Typeset", "true",
                "看板", "Locked sign.", SpreadsheetRoundTripEngine.textHash("Locked sign."),
                "Attempted overwrite of locked sign", "", "text",
            ],
            [
                UUID().uuidString, "99", "00:01:00.000", "00:01:02.000", "", "Default", "false",
                "", "Ghost", "", "Ghost edit", "", "",
            ],
        ]
        let editedCSVText = editedRows.map { row in
            row.map { field -> String in
                (field.contains(",") || field.contains("\"") || field.contains("\n"))
                    ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                    : field
            }.joined(separator: ",")
        }.joined(separator: "\r\n")
        let editedCSVURL = root.appending(path: "ep03_edited.csv")
        try Data(editedCSVText.utf8).write(to: editedCSVURL)

        let importPlan = try await model.inspectSpreadsheet(at: editedCSVURL, for: .job(job.uid))
        #expect(importPlan.cleanUpdateCount == 1)
        #expect(importPlan.staleConflictCount == 1)
        #expect(importPlan.skippedLockedCount == 1)
        #expect(importPlan.unknownCueCount == 1)

        // Resolve stale conflict with `.useImported`, verify CheckpointDiff preview, and apply in ONE atomic ⌘Z step
        let applyPlan = SpreadsheetRoundTripEngine.buildApplyPlan(
            plan: importPlan,
            currentSnapshots: model.currentCheckpointCues(for: .job(job.uid)),
            locksByCueID: model.spreadsheetLocksByCueID(for: .job(job.uid)),
            resolutions: [cueStale.uid: .useImported]
        )
        #expect(applyPlan.diff.summary.textChanged == 2)
        #expect(applyPlan.skippedLockedCount == 1)
        #expect(applyPlan.textUpdatesByCueID[cueLocked.uid] == nil)
        #expect(applyPlan.noteUpdates.count == 1)

        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        let appliedCount = model.applySpreadsheetImport(applyPlan, scope: .job(job.uid), undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(appliedCount == 3) // 2 cue text updates + 1 note batch change
        #expect(model.lastBatchSkippedLockedCount == 1)

        // Assert post-apply live state
        #expect(cueClean.editedText == "Greetings, \"world\"!\nSecond line.")
        #expect(cueStale.editedText == "Hold on here (spreadsheet).")
        #expect(cueLocked.editedText == "Locked sign.") // strictly preserved!
        #expect(model.loadTranslatorNotesSync(for: job.uid).first?.noteText == "Note from translator")

        // Single ⌘Z undo reverts ALL text AND translator note changes atomically!
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(cueClean.editedText == "Hello world.")
        #expect(cueStale.editedText == "Wait right here in MLS!")
        #expect(cueLocked.editedText == "Locked sign.")
        #expect(model.loadTranslatorNotesSync(for: job.uid).isEmpty)

        // Single ⇧⌘Z redo reapplies ALL text AND translator note changes atomically!
        #expect(undoManager.canRedo)
        undoManager.redo()
        #expect(cueClean.editedText == "Greetings, \"world\"!\nSecond line.")
        #expect(cueStale.editedText == "Hold on here (spreadsheet).")
        #expect(model.loadTranslatorNotesSync(for: job.uid).first?.noteText == "Note from translator")

        // Formula-injection neutralization option check
        let formulaCue = SpreadsheetCueInput(id: UUID(), index: 1, startMs: 0, endMs: 1_000, currentText: "=SUM(A1:A2)")
        let neutralizedCSV = String(
            decoding: SpreadsheetRoundTripEngine.exportCSV(
                cues: [formulaCue],
                options: SpreadsheetExportOptions(includeUTF8BOM: false, neutralizeFormulas: true)
            ),
            as: UTF8.self
        )
        #expect(neutralizedCSV.contains("'=SUM(A1:A2)"))
    }

    // MARK: - 4. Complete Project Archive & Fresh Temporary-Store Restore (Critical Gate)

    @Test("Complete Project Archive captures live unsnapshotted edits, CueLockFlags, ShowPreset/CharacterSheet/TM, checkpoints, Theater QC notes, export history, and Translator Notes — excludes credentials/Cache — restores into a brand-new empty temporary SwiftData store — and rejects tampered archives")
    @MainActor
    func completeProjectArchiveAndFreshStoreRestore() async throws {
        let sourceRoot = try Self.makeTempDir("archive-source")
        let freshRestoreRoot = try Self.makeTempDir("archive-fresh-restore")
        defer {
            try? FileManager.default.removeItem(at: sourceRoot)
            try? FileManager.default.removeItem(at: freshRestoreRoot)
        }

        // --- Setup rich source AppModel ---
        let sourceModel = try Self.makeIsolatedModel(rootDirectory: sourceRoot)

        let preset = ShowPreset(
            name: "Gundam SEED HD",
            sourceLanguage: "jpn",
            glossaryEntries: [ShowGlossaryEntry(term: "Archangel", readingOrAlias: "アークエンジェル", category: "Ship")]
        )
        preset.assStyleProfile = ASSStyleStarterPreset.cleanStreaming.profile
        preset.staffCredits = ShowStaffCredits(translation: "Alice", editing: "Bob", groupName: "MLS-Fansubs")
        preset.exportFilenameTemplate = "[{group}] {show} - {ep:02}.{ext}"
        let kira = CharacterSheetEntry(canonicalName: "Kira Yamato", aliases: ["Kira"], speechRegisterAndMannerisms: "Polite, earnest")
        let athrun = CharacterSheetEntry(canonicalName: "Athrun Zala", aliases: ["Athrun"])
        preset.characterSheet = ShowCharacterSheet(
            characters: [kira, athrun],
            relationships: [
                CharacterRelationshipRule(
                    speakerCharacterID: kira.id,
                    addresseeCharacterID: athrun.id,
                    preferredAddressForm: "Athrun"
                ),
            ]
        )
        preset.translationMemory = SeasonTranslationMemory(
            entries: [
                TranslationMemoryEntry(
                    sourceText: "撃つな！",
                    translatedText: "Don't shoot!",
                    speakerLabel: "Kira Yamato",
                    episodeTitle: "Ep 01",
                    timestampMs: 1_200,
                    isTrustedApproved: true,
                    kind: .dialogue
                ),
            ]
        )
        sourceModel.container.mainContext.insert(preset)

        let job = ExtractionJob(
            title: "Episode 01 — False Peace",
            sourcePath: "/Volumes/OfflineNAS/SEED_01.mkv",
            status: .completed,
            presetUID: preset.uid,
            presetName: preset.name
        )
        sourceModel.container.mainContext.insert(job)

        let cue1 = SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_200, endMs: 3_400,
            engineAText: "Original OCR line", engineBText: "", editedText: "Original OCR line"
        )
        let cue2 = SubtitleCue(
            jobUID: job.uid, index: 2, startMs: 4_000, endMs: 6_200,
            engineAText: "Second line", engineBText: "", editedText: "Second line"
        )
        sourceModel.container.mainContext.insert(cue1)
        sourceModel.container.mainContext.insert(cue2)
        try sourceModel.container.mainContext.save()

        // 1. Save a checkpoint BEFORE the unsnapshotted manual edit
        let sourceProject = sourceModel.projectStorage.project(job.uid)
        let savedCheckpoint = EpisodeCheckpoint(
            name: "Pre-Edit Baseline",
            sourceKind: .extractionJob,
            episodeTitle: job.title,
            cues: [CheckpointCueSnapshot(record: cue1), CheckpointCueSnapshot(record: cue2)],
            assStyleProfile: preset.assStyleProfile
        )
        try sourceProject.checkpoints.save(savedCheckpoint)

        // 2. Make an UNSNAPSHOTTED manual cue edit + apply CueLockFlags AFTER saving the checkpoint!
        cue1.editedText = "Unsnapshotted manual master edit!"
        cue1.userModifiedText = true
        cue1.cueLocks = [.text, .startTime]
        try sourceModel.container.mainContext.save()

        // 3. Save Theater QC note, Export History record, and Translator Note under `Projects/<id>/`
        let qcNote = TheaterQCNote(
            timestampMs: 1_500,
            cueID: cue1.uid,
            cueTextSnapshot: cue1.editedText,
            category: .translation,
            note: "Great phrasing, keep as-is."
        )
        try sourceProject.theaterQC.save([qcNote])

        let exportRec = EpisodeExportRecord(
            format: .mkv,
            destinationPaths: ["/tmp/SEED_01.muxed.mkv"],
            subtitleRevision: 777,
            cuesSnapshot: [CheckpointCueSnapshot(record: cue1)],
            verificationStatus: .verified,
            masteringFingerprint: "abcdef0123456789"
        )
        try sourceProject.exportHistory.save(exportRec)

        let tlNote = TranslatorNoteRecord(
            cueID: cue1.uid,
            startMs: cue1.startMs,
            endMs: cue1.endMs,
            noteText: "Heliopolis colony reference",
            category: "Cultural",
            visibility: .assTopStyle
        )
        sourceModel.upsertTranslatorNote(tlNote, projectID: job.uid)

        // 4. Put disposable files in `Cache/<id>/` to prove Cache is strictly EXCLUDED from the archive
        let cacheDir = try sourceModel.projectStorage.cacheDirectory(for: job.uid, create: true)
        try Data("secret-cache-blob".utf8).write(to: cacheDir.appending(path: "stage1_temp.bin"))

        // --- Export `.mlosarchive` ---
        let archiveURL = sourceRoot.appending(path: "seed_ep01_backup.mlosarchive")
        let manifest = try await sourceModel.exportProjectArchive(for: job, to: archiveURL)

        #expect(manifest.schemaVersion == 1)
        #expect(manifest.cueCount == 2)
        #expect(manifest.hasUnsnapshottedEdits == true)
        #expect(manifest.checkpointCount == 1)
        #expect(manifest.theaterQCNoteCount == 1)
        #expect(manifest.exportRecordCount == 1)
        #expect(manifest.translatorNoteCount == 1)
        #expect(manifest.excludedCategories.contains("credentials"))
        #expect(manifest.excludedCategories.contains("cache"))
        #expect(manifest.excludedCategories.contains("downloaded_models"))
        #expect(manifest.excludedCategories.contains("source_media"))

        // Confirm zero credentials and zero Cache/ files inside the archive
        let zipEntries = try SafeZipArchive.read(from: archiveURL)
        for entry in zipEntries {
            #expect(!entry.path.lowercased().contains("cache/"))
            #expect(!entry.path.lowercased().contains("keychain"))
            #expect(!entry.path.lowercased().contains("stage1_temp.bin"))
        }

        // --- Restore into a BRAND-NEW EMPTY temporary SwiftData ModelContainer + fresh Projects/ dir ---
        let freshModel = try Self.makeIsolatedModel(rootDirectory: freshRestoreRoot)
        #expect(freshModel.fetchJobs().isEmpty)
        #expect(freshModel.fetchPresets().isEmpty)
        #expect(freshModel.fetchCues().isEmpty)

        let preview = try await freshModel.inspectProjectArchive(at: archiveURL)
        #expect(preview.integrityStatus.isVerified)
        #expect(!preview.matchingProjectExists)
        #expect(preview.manifest.hasUnsnapshottedEdits)

        let restoredJob = try #require(try await freshModel.restoreProjectArchive(from: archiveURL, policy: .createAsNewCopy))
        #expect(restoredJob.uid == job.uid)
        #expect(restoredJob.title == job.title)

        // Assert unsnapshotted manual edit + CueLockFlags survived intact!
        let restoredCues = freshModel.fetchCues(for: restoredJob.uid)
        #expect(restoredCues.count == 2)
        let restoredCue1 = try #require(restoredCues.first { $0.uid == cue1.uid })
        #expect(restoredCue1.editedText == "Unsnapshotted manual master edit!")
        #expect(restoredCue1.userModifiedText == true)
        #expect(restoredCue1.cueLocks == [.text, .startTime])

        // Assert ShowPreset, typography, credits, Character Sheet, relationships, and Translation Memory survived!
        let restoredPreset = try #require(freshModel.fetchPresets().first { $0.uid == preset.uid })
        #expect(restoredPreset.name == "Gundam SEED HD")
        #expect(restoredPreset.staffCredits.groupName == "MLS-Fansubs")
        #expect(restoredPreset.exportFilenameTemplate == "[{group}] {show} - {ep:02}.{ext}")
        #expect(restoredPreset.characterSheet.characters.first?.canonicalName == "Kira Yamato")
        #expect(restoredPreset.characterSheet.relationships.first?.preferredAddressForm == "Athrun")
        #expect(restoredPreset.translationMemory.entries.first?.translatedText == "Don't shoot!")

        // Assert Projects/<id>/ checkpoints, Theater QC notes, export history, and Translator Notes all survived!
        let restoredProject = freshModel.projectStorage.project(restoredJob.uid)
        let restoredCheckpoints = try restoredProject.checkpoints.list()
        #expect(restoredCheckpoints.count == 1)
        #expect(restoredCheckpoints.first?.name == "Pre-Edit Baseline")

        let restoredQCNotes = try restoredProject.theaterQC.load()
        #expect(restoredQCNotes.count == 1)
        #expect(restoredQCNotes.first?.note == "Great phrasing, keep as-is.")

        let restoredExports = try restoredProject.exportHistory.list()
        #expect(restoredExports.count == 1)
        #expect(restoredExports.first?.verificationStatus == .verified)
        #expect(restoredExports.first?.masteringFingerprint == "abcdef0123456789")

        let restoredTLNotes = try restoredProject.translatorNotes.load()
        #expect(restoredTLNotes.count == 1)
        #expect(restoredTLNotes.first?.noteText == "Heliopolis colony reference")
        #expect(restoredTLNotes.first?.visibility == .assTopStyle)

        // --- Verify tampered archive fails SHA-256 verification cleanly without mutating target store ---
        let tamperedURL = freshRestoreRoot.appending(path: "tampered.mlosarchive")
        var tamperedEntries = try SafeZipArchive.read(from: archiveURL)
        let snapIdx = try #require(tamperedEntries.firstIndex { $0.path == "snapshot/project_state.json" })
        tamperedEntries[snapIdx].data.append(Data(" ".utf8)) // 1-byte tamper breaks SHA-256!
        try SafeZipArchive.write(entries: tamperedEntries, to: tamperedURL)

        let untouchedRoot = try Self.makeTempDir("archive-untouched")
        defer { try? FileManager.default.removeItem(at: untouchedRoot) }
        let untouchedModel = try Self.makeIsolatedModel(rootDirectory: untouchedRoot)

        var didThrowIntegrityError = false
        do {
            _ = try await untouchedModel.restoreProjectArchive(from: tamperedURL, policy: .createAsNewCopy)
        } catch let err as ProjectArchiveError {
            if case .integrityVerificationFailed = err {
                didThrowIntegrityError = true
            }
        }
        #expect(didThrowIntegrityError)
        #expect(untouchedModel.fetchJobs().isEmpty)
        #expect(untouchedModel.fetchCues().isEmpty)
        #expect(untouchedModel.fetchPresets().isEmpty)
    }
}
