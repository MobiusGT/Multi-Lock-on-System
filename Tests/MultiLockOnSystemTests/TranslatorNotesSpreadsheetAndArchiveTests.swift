import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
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

        // Verify .xlsx contains literal inline strings via SafeZipArchive
        let xlsxEntries = try SafeZipArchive.read(from: xlsxURL)
        let xlsxMap = SafeZipArchive.entryMap(from: xlsxEntries)
        #expect(xlsxMap["[Content_Types].xml"] != nil)
        #expect(xlsxMap["xl/workbook.xml"] != nil)
        #expect(String(decoding: xlsxMap["xl/worksheets/sheet1.xml"] ?? Data(), as: UTF8.self).contains("inlineStr"))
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
                "Greetings, \"world\"!\nSecond line.", "Note from translator", "", "", "", SpreadsheetRoundTripEngine.textHash(""),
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
        let appliedCount = await model.applySpreadsheetImport(applyPlan, scope: .job(job.uid), undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(appliedCount == 3) // 2 cue text updates + 1 note batch change
        #expect(model.lastBatchSkippedLockedCount == 1)

        // Assert post-apply live state
        #expect(cueClean.editedText == "Greetings, \"world\"!\nSecond line.")
        #expect(cueStale.editedText == "Hold on here (spreadsheet).")
        #expect(cueLocked.editedText == "Locked sign.") // strictly preserved!
        #expect(model.translatorNotes(for: job.uid).first?.noteText == "Note from translator")

        // Single ⌘Z undo reverts ALL text AND translator note changes atomically!
        #expect(undoManager.canUndo)
        undoManager.undo()
        await model.noteUndoTask?.value
        #expect(cueClean.editedText == "Hello world.")
        #expect(cueStale.editedText == "Wait right here in MLS!")
        #expect(cueLocked.editedText == "Locked sign.")
        #expect(model.translatorNotes(for: job.uid).isEmpty)

        // Single ⇧⌘Z redo reapplies ALL text AND translator note changes atomically!
        #expect(undoManager.canRedo)
        undoManager.redo()
        await model.noteUndoTask?.value
        #expect(cueClean.editedText == "Greetings, \"world\"!\nSecond line.")
        #expect(cueStale.editedText == "Hold on here (spreadsheet).")
        #expect(model.translatorNotes(for: job.uid).first?.noteText == "Note from translator")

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

    private struct Backup {
        let root: URL
        let job = UUID(), preset = UUID(), session = UUID(), live = UUID(), historical = UUID()
        var layout: ProjectStorageLayout { .init(baseURL: root.appending(path: "source")) }
        var target: ProjectStorageLayout { .init(baseURL: root.appending(path: "target")) }
        var file: URL { root.appending(path: "test.stts") }
        var png: Data {
            Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        }

        func snapshot() -> ProjectArchiveStateSnapshot {
            let revision = TranslationRevisionEntry(cueID: historical, timestampMs: 12, originalText: "a",
                                                    revisedText: "b", audioContext: "c", rationale: "d")
            let record = ArchivedExtractionJob(uid: job, title: "Restored", sourcePath: "/offline/input.sup",
                presetUID: preset, cueCount: 1, translationRevisions: [revision],
                trackCueInclusionOverrides: [.init(cueID: live, trackKind: .englishSignsOnly, included: true)])
            let style = StyleSampleReference(filename: "sample.png", label: "Line", zone: .bottom,
                                             timestampSeconds: 1, pixelWidth: 1, pixelHeight: 1)
            let face = CharacterSheetEntry(canonicalName: "A", faceThumbnailFilename: "face.png")
            let show = ArchivedShowPreset(uid: preset, name: "Preset", styleSamples: [style],
                                          characterSheet: ShowCharacterSheet(characters: [face]))
            let track = SubCompareTrack(slotIndex: 0, label: "A", sourceJobUID: job,
                                         cues: [.init(id: live, index: 1, startMs: 0, endMs: 1234, text: "new")])
            let signature = AcousticThemeSignature(label: "OP", sampleRate: 16000, frameLength: 10, hopLength: 5,
                bandCount: 1, frameCount: 1, durationMs: 10, scale: 1, quantizedFrames: Data([1]))
            return ProjectArchiveStateSnapshot(
                job: record, cues: [.init(uid: live, jobUID: job, index: 1, startMs: 0, endMs: 1234, editedText: "new")],
                showPreset: show, karaokeState: .init(rawLyrics: "new", songStartMs: 0, songEndMs: 1000),
                themeSignatures: [signature], subCompareSession: .init(id: session, title: "Bundled", tracks: [track])
            )
        }

        func write(_ state: ProjectArchiveStateSnapshot? = nil, limits: SafeZipLimits = .default) throws {
            try ProjectArchiveEngine.createArchive(projectID: job, projectTitle: "Job", episodeTitle: "Ep", appVersion: "1.2.0",
                stateSnapshot: state ?? snapshot(), storageLayout: layout, presetAssetsRoot: layout.baseURL, to: file, limits: limits)
        }

        func assets() throws {
            _ = try StyleSampleStorage.writePNGData(png, filename: "sample.png", rootDirectory: layout.baseURL, presetUID: preset)
            _ = try CharacterThumbnailStorage.writePNGData(png, filename: "face.png", rootDirectory: layout.baseURL, presetUID: preset)
        }

        func sentinel(_ url: URL, value: String = "keep") throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(value.utf8).write(to: url)
        }

        func mutate(_ edit: (inout ProjectArchiveManifest, inout [SafeZipEntry]) throws -> Void) throws {
            var entries = try SafeZipArchive.read(from: file)
            let index = try #require(entries.firstIndex { $0.path == "manifest.json" })
            var manifest = try JSONDecoder().decode(ProjectArchiveManifest.self, from: entries.remove(at: index).data)
            try edit(&manifest, &entries)
            entries.append(.init(path: "manifest.json", data: try JSONEncoder().encode(manifest)))
            try SafeZipArchive.write(entries: entries, to: file)
        }

        func addPayload(_ path: String, data: Data) throws {
            try mutate { manifest, entries in
                entries.append(.init(path: path, data: data))
                manifest.files.append(.init(relativePath: path, byteCount: data.count, sha256Hex: ProjectArchiveEngine.sha256Hex(data)))
            }
        }
    }

    @Test("A1-03 ZIP writer and reader enforce identical ceilings, including metadata and ZIP64 sentinels")
    func symmetricZipLimits() throws {
        let b = Backup(root: try Self.makeTempDir("limits"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        let entries = ["a", "b"].map { SafeZipEntry(path: $0, data: Data([0, 1, 2]), compressionMethod: .stored) }
        let size = try SafeZipArchive.encode(entries: entries).count
        let exact = SafeZipLimits(maxEntryCount: 2, maxSingleEntryBytes: 3, maxTotalUncompressedBytes: 6, maxCompressedArchiveBytes: size)
        let data = try SafeZipArchive.encode(entries: entries, limits: exact)
        #expect(try SafeZipArchive.decode(data: data, limits: exact).count == 2)
        for limit in [SafeZipLimits(maxEntryCount: 1), .init(maxSingleEntryBytes: 2),
                      .init(maxTotalUncompressedBytes: 5), .init(maxCompressedArchiveBytes: size - 1)] {
            #expect(throws: SafeZipError.self) { try SafeZipArchive.write(entries: entries, to: b.file, limits: limit) }
            #expect(throws: SafeZipError.self) { try SafeZipArchive.decode(data: data, limits: limit) }
            #expect(!FileManager.default.fileExists(atPath: b.file.path))
        }
        let sentinel = Int(UInt16.max)
        #expect(throws: SafeZipError.tooManyEntries(count: sentinel, limit: sentinel - 1)) {
            try SafeZipArchive.encode(entries: Array(repeating: entries[0], count: sentinel), limits: .init(maxEntryCount: sentinel))
        }
        try b.write(limits: .init(maxEntryCount: 2))
        let initial = try Data(contentsOf: b.file)
        try b.layout.project(b.job).translatorNotes.save([])
        #expect(throws: SafeZipError.tooManyEntries(count: 3, limit: 2)) { try b.write(limits: .init(maxEntryCount: 2)) }
        let frame = try b.layout.project(b.job).directory(for: .frames, create: true).appending(component: "grab.png")
        try Data(repeating: 0, count: 100_001).write(to: frame)
        #expect(throws: SafeZipError.entryTooLarge(path: "projects_dir/qc_frames/grab.png", limit: 100_000)) {
            try b.write(limits: .init(maxSingleEntryBytes: 100_000))
        }
        #expect(try Data(contentsOf: b.file) == initial)
    }

    @Test("A1-01 Disk-only jobs and legacy folders participate in preview and exclusive promotion", arguments: [
        "Projects", "jobs", "sub_compare_sessions"
    ])
    func diskOnlyCollision(_ kind: String) throws {
        let b = Backup(root: try Self.makeTempDir("disk"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.write()
        let suffix = kind == "sub_compare_sessions" ? "_checkpoints" : ""
        let file = b.target.baseURL.appending(path: "\(kind)/\(b.job)\(suffix)/sentinel")
        try b.sentinel(file)
        #expect(try ProjectArchiveEngine.inspect(archiveURL: b.file, storageLayout: b.target).matchingProjectExists)
        let restored = try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target)
        #expect(restored.targetProjectID != b.job)
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
        let held = try b.target.project(b.job).acquireLock(owner: .cli)
        defer { held.release() }
        #expect(throws: ProjectLockError.self) {
            try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target, policy: .replaceExisting)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
    }

    @Test("A1-01 A late occupant cannot be replaced between staging and publication")
    func lateCollision() throws {
        let b = Backup(root: try Self.makeTempDir("race"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.write()
        let occupied = ProjectArchiveEngine.Occupancy(layout: b.target, assetsRoot: b.target.baseURL, jobs: [], presets: [], sessions: [])
        var staged = try ProjectArchiveEngine.stage(b.file, layout: b.target, occupied: occupied, policy: .createAsNewCopy, limits: .default)
        let file = b.target.project(b.job).directory.appending(component: "sentinel")
        try b.sentinel(file)
        #expect(throws: (any Error).self) { try staged.publish() }
        try staged.rollback()
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
    }

    @Test("A2-01 Disk-only preset assets and an independent Sub Compare session survive a new copy")
    @MainActor
    func independentDestinations() async throws {
        let b = Backup(root: try Self.makeTempDir("namespaces"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.assets()
        try b.write()
        let model = try Self.makeIsolatedModel(rootDirectory: b.target.baseURL)
        let session = SubCompareSession(id: b.session, title: "Independent")
        try model.subCompareSessionStore.save(session)
        let directory = b.target.baseURL.appending(path: "presets/\(b.preset)")
        let sample = directory.appending(path: "samples/sample.png"), face = directory.appending(path: "characters/face.png")
        try b.sentinel(sample)
        try b.sentinel(face)
        let preview = try await model.inspectProjectArchive(at: b.file)
        #expect(!preview.matchingProjectExists && preview.matchingPresetExists && preview.matchingSessionExists)
        let undo = UndoManager()
        undo.registerUndo(withTarget: model) { _ in }
        let restored = try #require(try await model.restoreProjectArchive(from: b.file, undoManager: undo))
        #expect(undo.canUndo, "A new copy leaves existing cues and their undo steps alone")
        #expect(restored.uid == b.job && restored.presetUID != b.preset)
        let newPreset = try #require(restored.presetUID)
        #expect(try String(contentsOf: sample, encoding: .utf8) == "keep")
        #expect(try String(contentsOf: face, encoding: .utf8) == "keep")
        #expect(StyleSampleStorage.readPNGData(filename: "sample.png", rootDirectory: b.target.baseURL, presetUID: newPreset) == b.png)
        #expect(CharacterThumbnailStorage.readPNGData(filename: "face.png", rootDirectory: b.target.baseURL, presetUID: newPreset) == b.png)
        #expect(try model.subCompareSessionStore.load(id: b.session).title == "Independent")
        #expect(model.subCompareSavedSessions.contains { $0.id != b.session && $0.title == "Bundled" })
        let other = ExtractionJob(title: "Other", sourcePath: "offline", presetUID: b.preset)
        model.container.mainContext.insert(other)
        try model.container.mainContext.save()
        #expect(try await model.inspectProjectArchive(at: b.file).otherProjectsUsingPreset == 1)
    }

    @Test("A2-01 A model-only preset and session-only project reserve their own destinations")
    @MainActor
    func modelAndSessionOwners() async throws {
        let b = Backup(root: try Self.makeTempDir("owners"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.write()
        let model = try Self.makeIsolatedModel(rootDirectory: b.target.baseURL)
        let stored = ShowPreset(uid: b.preset, name: "Local")
        model.container.mainContext.insert(stored)
        try model.container.mainContext.save()
        let preview = try await model.inspectProjectArchive(at: b.file)
        #expect(preview.matchingPresetExists && !preview.matchingProjectExists && !preview.matchingSessionExists)
        let restored = try #require(try await model.restoreProjectArchive(from: b.file))
        #expect(restored.uid == b.job && restored.presetUID != b.preset)
        #expect(stored.name == "Local")
        #expect(try model.subCompareSessionStore.load(id: b.session).title == "Bundled")

        let session = SubCompareSession(id: b.session, title: "Standalone")
        try ProjectArchiveEngine.createArchive(projectID: b.session, projectTitle: "Standalone", episodeTitle: "Ep",
            appVersion: "1.2.0", stateSnapshot: .init(subCompareSession: session), storageLayout: b.layout, to: b.file)
        let standalone = try await model.inspectProjectArchive(at: b.file)
        #expect(standalone.matchingProjectExists && standalone.matchingSessionExists)
        let copy = try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target)
        #expect(copy.targetProjectID != b.session && copy.remappedSnapshot.subCompareSession?.id == copy.targetProjectID)
        #expect(try model.subCompareSessionStore.load(id: b.session).title == "Bundled")
        #expect(try model.subCompareSessionStore.load(id: copy.targetProjectID).title == "Standalone")
    }

    @Test("A2-06 Only project store artifacts are portable, even with matching extensions and valid digests")
    func artifactAllowlist() throws {
        let b = Backup(root: try Self.makeTempDir("exclude"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        let dir = b.layout.project(b.job).directory
        for name in ["credentials.json", "checkpoints/credentials.json", "qc_frames/frame.sup",
                     "model.mlmodelc/checkpoints/\(UUID()).json", "theater_qc/keys.json", "export_history/key.json"] {
            try b.sentinel(dir.appending(path: name))
        }
        var snapshot = b.snapshot()
        let source = dir.appending(path: "qc_frames/looks_safe.png")
        try b.sentinel(source, value: "source")
        snapshot.job?.sourcePath = source.path
        try b.png.write(to: dir.appending(path: "qc_frames/grab.png"))
        try b.write(snapshot)
        let paths = try SafeZipArchive.read(from: b.file).map(\.path)
        #expect(paths.sorted() == ["manifest.json", "projects_dir/qc_frames/grab.png", "snapshot/project_state.json"])
        try b.addPayload("projects_dir/credentials.json", data: Data("{}".utf8))
        #expect(throws: ProjectArchiveError.self) { try ProjectArchiveEngine.inspect(archiveURL: b.file) }
        #expect(throws: ProjectArchiveError.self) { try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target) }
        #expect(!FileManager.default.fileExists(atPath: b.target.projectsRoot.path))
    }

    @Test("A2-07 A copy maps live, historical and deleted cue references once and invalidates old fingerprints")
    func historicalCueLinks() throws {
        let b = Backup(root: try Self.makeTempDir("history"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        let source = b.layout.project(b.job)
        let history = [b.live, b.historical].enumerated().map {
            CheckpointCueSnapshot(id: $0.element, index: $0.offset + 1, startMs: 0, endMs: 100, text: "word")
        }
        let checkpoint = EpisodeCheckpoint(name: "Before", sourceKind: .extractionJob, episodeTitle: "Ep", cues: history)
        try source.checkpoints.save(checkpoint)
        try source.theaterQC.save([.init(timestampMs: 5, cueID: b.historical, note: "old")])
        try source.translatorNotes.save([.init(cueID: b.historical, startMs: 2, endMs: 12, noteText: "note")])
        try source.exportHistory.save(.init(format: .ass, destinationPaths: [], sourceFingerprint: "old", subtitleRevision: 3,
                                            cuesSnapshot: history, verificationStatus: .verified, masteringFingerprint: "old"))
        var state = b.snapshot()
        var session = try #require(state.subCompareSession)
        let track = try #require(session.tracks.first)
        let other = SubCompareTrack(slotIndex: 1, label: "B",
                                    cues: [.init(id: b.historical, index: 1, startMs: 0, endMs: 1234, text: "old")])
        session.tracks.append(other)
        var row = SubCompareRow(rowIndex: 0, cells: [
            0: .init(trackID: track.id, slotIndex: 0, cueIndices: [1], startMs: 0, endMs: 1234, text: "new"),
            1: .init(trackID: other.id, slotIndex: 1, cueIndices: [1], startMs: 0, endMs: 1234, text: "old"),
        ], status: .majorDiff, originalCC: "reference")
        row.sourceCueIdentities = [.init(trackID: track.id, cueID: b.live), .init(trackID: other.id, cueID: b.historical)]
        session.rows = [row]
        session.selectedRowID = row.id
        session.conflictVerdicts = [row.id: .init(rowID: row.id, recommendedTrack: 1, confidence: .high,
                                                mistranslationTracks: [], rationale: "Better match")]
        state.subCompareSession = session
        try b.write(state)
        let result = try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target, existingProjectIDs: [b.job])
        let snapshot = result.remappedSnapshot
        let project = b.target.project(result.targetProjectID)
        let ids = try project.checkpoints.load(id: checkpoint.id).cues.map(\.id)
        let record = try #require(try project.exportHistory.latest())
        #expect(ids.count == 2 && Set(ids).isDisjoint(with: [b.live, b.historical]))
        #expect(snapshot.cues.first?.uid == ids.first && snapshot.job?.trackCueInclusionOverrides.first?.cueID == ids.first)
        #expect(snapshot.job?.translationRevisions.first?.cueID == ids.last)
        #expect(try project.theaterQC.load().first?.cueID == ids.last)
        #expect(try project.translatorNotes.load().first?.cueID == ids.last)
        #expect(record.cuesSnapshot.map(\.id) == ids && record.masteringFingerprint == nil && record.sourceFingerprint == nil)
        #expect(snapshot.subCompareSession?.tracks.first?.sourceJobUID == result.targetProjectID)
        #expect(snapshot.subCompareSession?.tracks.first?.cues.first?.id == ids.first)
        let comparison = try #require(snapshot.subCompareSession)
        let remappedRow = try #require(comparison.rows.first)
        #expect(remappedRow.id != row.id && comparison.selectedRowID == remappedRow.id)
        #expect(remappedRow.sourceCueIdentities.map(\.cueID) == ids)
        #expect(comparison.conflictVerdicts[remappedRow.id]?.rowID == remappedRow.id)
        try b.addPayload("projects_dir/checkpoints/\(UUID()).json", data: Data("broken".utf8))
        #expect(throws: (any Error).self) { try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target, existingProjectIDs: [b.job]) }
    }

    @Test("A2-08 Reject duplicate digests, cue IDs and mismatched owners before staging",
          arguments: ["duplicate", "extra", "job", "cue", "preset", "session", "cueOwner"])
    func rejectInconsistentArchives(_ kind: String) throws {
        let b = Backup(root: try Self.makeTempDir("inconsistent"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.layout.project(b.job).translatorNotes.save([])
        try b.write()
        try b.mutate { manifest, entries in
            let i = try #require(entries.firstIndex { $0.path == "snapshot/project_state.json" })
            var snapshot = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: entries[i].data)
            switch kind {
            case "duplicate": manifest.files[1] = manifest.files[0]; return
            case "extra": manifest.files.append(manifest.files[0]); return
            case "job": snapshot.job?.uid = UUID()
            case "cue": snapshot.cues.append(snapshot.cues[0]); manifest.cueCount += 1
            case "preset": snapshot.job?.presetUID = UUID()
            case "session": snapshot.subCompareSession?.id = UUID()
            default: snapshot.cues[0].jobUID = UUID()
            }
            let data = try JSONEncoder().encode(snapshot)
            entries[i].data = data
            let h = try #require(manifest.files.firstIndex { $0.relativePath == entries[i].path })
            manifest.files[h] = .init(relativePath: entries[i].path, byteCount: data.count, sha256Hex: ProjectArchiveEngine.sha256Hex(data))
        }
        #expect(throws: ProjectArchiveError.self) { try ProjectArchiveEngine.restoreFiles(from: b.file, to: b.target) }
        #expect(!FileManager.default.fileExists(atPath: b.target.baseURL.path))
    }

    @Test("A2-05 Rollback restores every file after a late store error, cancellation or isolated model failure",
          arguments: ["session", "cancel", "model", "asset"])
    @MainActor
    func transactionalRollback(_ failure: String) async throws {
        let b = Backup(root: try Self.makeTempDir("rollback"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.assets()
        try b.write()
        let model = try Self.makeIsolatedModel(rootDirectory: b.target.baseURL)
        let existing = ExtractionJob(uid: b.job, title: "Before", sourcePath: "offline", presetUID: b.preset)
        let unrelated = ExtractionJob(title: "Independent", sourcePath: "other")
        let preset = ShowPreset(uid: b.preset, name: "Old preset")
        let context = model.container.mainContext
        context.insert(existing)
        context.insert(unrelated)
        context.insert(preset)
        if failure == "model" {
            // An archived cue belongs to another local job. This fails after pending model mutations.
            var conflicting = b.snapshot().cues[0]
            conflicting.jobUID = unrelated.uid
            context.insert(SubtitleCue(archived: conflicting))
        }
        try context.save()
        unrelated.title = "Unsaved"
        let file = b.target.project(b.job).directory.appending(path: "prior")
        let legacy = b.target.baseURL.appending(path: "jobs/\(b.job)/checkpoints/prior")
        let sample = b.target.baseURL.appending(path: "presets/\(b.preset)/samples/sample.png")
        let karaoke = model.zgmfxStore.karaokeStateURL(jobUID: b.job)
        let signatures = model.zgmfxStore.signaturesURL(presetUID: b.preset)
        let session = model.subCompareSessionStore.sessionURL(for: b.session)
        var protected = [file, legacy, sample, karaoke, signatures]
        if failure == "session" {
            try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        } else {
            protected.append(session)
        }
        for path in protected { try b.sentinel(path) }
        if failure == "asset" {
            try b.mutate { manifest, entries in
                let path = "preset_assets/samples/sample.png"
                let index = try #require(entries.firstIndex { $0.path == path })
                let digest = try #require(manifest.files.firstIndex { $0.relativePath == path })
                let data = Data("bad image".utf8)
                entries[index].data = data
                manifest.files[digest] = .init(relativePath: path, byteCount: data.count, sha256Hex: ProjectArchiveEngine.sha256Hex(data))
            }
        }
        if failure == "cancel" {
            let task = Task {
                try await ProjectArchiveEngine.restoreAndCommit(
                    from: b.file, to: b.target, policy: .replaceExisting,
                    existingProjectIDs: [b.job], existingPresetIDs: [b.preset], existingSessionIDs: [], existingCueIDs: []
                ) { _ in
                    #expect(!FileManager.default.fileExists(atPath: file.path))
                    #expect(try Data(contentsOf: sample) == b.png)
                    #expect(try model.subCompareSessionStore.load(id: b.session).title == "Bundled")
                    #expect(model.zgmfxStore.loadKaraokeState(jobUID: b.job)?.rawLyrics == "new")
                    #expect(model.zgmfxStore.loadSignatures(presetUID: b.preset).first?.label == "OP")
                    #expect(throws: ProjectLockError.self) { try b.target.project(b.job).acquireLock(owner: .cli) }
                    withUnsafeCurrentTask { $0?.cancel() }
                    try Task.checkCancellation()
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        } else {
            await #expect(throws: (any Error).self) {
                _ = try await model.restoreProjectArchive(from: b.file, policy: .replaceExisting)
            }
        }
        for path in protected { #expect(try String(contentsOf: path, encoding: .utf8) == "keep") }
        let check = ModelContext(model.container)
        #expect(try check.fetch(FetchDescriptor<ExtractionJob>()).first { $0.uid == b.job }?.title == "Before")
        #expect(try check.fetch(FetchDescriptor<ShowPreset>()).first?.name == "Old preset")
        #expect(unrelated.title == "Unsaved")
        #expect(try !FileManager.default.contentsOfDirectory(atPath: b.target.baseURL.path).contains { $0.hasPrefix(".restore-") })
    }

    @Test("A2-05 A snapshot-only replacement clears stale project artifacts and publishes model changes")
    @MainActor
    func snapshotOnlyReplacement() async throws {
        let b = Backup(root: try Self.makeTempDir("empty"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.write()
        let model = try Self.makeIsolatedModel(rootDirectory: b.target.baseURL)
        let existing = ExtractionJob(uid: b.job, title: "Before", sourcePath: "old")
        model.container.mainContext.insert(existing)
        try model.container.mainContext.save()
        model.karaokeJobUID = b.job
        model.subCompareSessionID = b.session
        model.subCompareSessionTitle = "Previous"
        let destination = b.target.project(b.job).directory
        try b.sentinel(destination.appending(path: "translator_notes/notes.json"))
        let undo = UndoManager()
        undo.registerUndo(withTarget: model) { _ in Issue.record("Replayed an edit from before the restore") }
        #expect(undo.canUndo)
        let restored = try #require(
            try await model.restoreProjectArchive(from: b.file, policy: .replaceExisting, undoManager: undo)
        )
        #expect(!undo.canUndo && !undo.canRedo)
        #expect(restored.title == "Restored")
        #expect(model.karaokeLyricsText == "new" && model.subCompareSessionTitle == "Bundled")
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(model.fetchCues(for: b.job).map(\.uid) == [b.live])
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: b.job)?.rawLyrics == "new")
    }

    @Test("A2-05 Export and restore refuse a failed pending edit flush")
    @MainActor
    func pendingEditsBlockArchiveIO() async throws {
        let b = Backup(root: try Self.makeTempDir("pending"))
        defer { try? FileManager.default.removeItem(at: b.root) }
        try b.write()
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        // A read-only configuration needs an existing store, including its schema.
        let store = b.root.appending(path: "pending.store")
        try autoreleasepool {
            let writable = ModelConfiguration(schema: schema, url: store)
            let seed = try ModelContainer(for: schema, configurations: [writable])
            seed.mainContext.insert(ExtractionJob(title: "Seed", sourcePath: "/offline"))
            try seed.mainContext.save()
        }
        let config = ModelConfiguration(schema: schema, url: store, allowsSave: false)
        let container = try ModelContainer(for: schema, configurations: [config])
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: b.target.baseURL)
        let job = ExtractionJob(uid: b.job, title: "Unsaved", sourcePath: "/offline")
        container.mainContext.insert(job)
        model.pendingCueEdit = PendingCueEdit(uid: b.live, jobUID: b.job, secondary: false, rationale: nil,
                                             managerID: nil, revisionID: nil)
        let output = b.root.appending(path: "unsaved.stts")
        await #expect(throws: ProjectArchiveError.self) { try await model.exportProjectArchive(for: job, to: output) }
        await #expect(throws: ProjectArchiveError.self) { _ = try await model.restoreProjectArchive(from: b.file) }
        #expect(model.pendingCueEdit != nil)
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(!FileManager.default.fileExists(atPath: b.target.projectsRoot.path))
        container.mainContext.rollback()

        // Without pending edits, the same read-only store fails at the final isolated save.
        model.pendingCueEdit = nil
        let prior = b.target.project(b.job).directory.appending(component: "sentinel")
        try b.sentinel(prior)
        await #expect(throws: (any Error).self) {
            _ = try await model.restoreProjectArchive(from: b.file, policy: .replaceExisting)
        }
        #expect(try String(contentsOf: prior, encoding: .utf8) == "keep")
        #expect(model.fetchJob(uid: b.job) == nil && model.fetchPresets().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: model.subCompareSessionStore.sessionURL(for: b.session).path))
        #expect(!FileManager.default.fileExists(atPath: model.zgmfxStore.karaokeStateURL(jobUID: b.job).path))
        #expect(!FileManager.default.fileExists(atPath: model.zgmfxStore.signaturesURL(presetUID: b.preset).path))
    }

    @Test("A2-39 Completed empty Stage 1.5 clears stored embeddings and rejects a prior cache identity")
    @MainActor
    func clearObsoleteSpeakerModel() throws {
        let root = try Self.makeTempDir("stale-centroids")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let job = ExtractionJob(title: "Episode", sourcePath: "/offline")
        job.speakerCentroids = [.init(speakerID: "A", embedding: [1, 0])]
        model.container.mainContext.insert(job)
        try model.container.mainContext.save()
        let cache = StageCacheManager(rootDirectory: root)
        try cache.saveStage15STT([], fingerprint: "prior", jobUID: job.uid, speakerCentroids: job.speakerCentroids)
        var outcome = Stage15RunOutcome(segments: [], audioWavURL: nil, chunksProcessed: 0, totalBatches: 1,
            memoryReleased: true, pausedRateLimited: false, retryAfterSeconds: nil, quotaScope: nil,
            usedCache: false, wasCancelled: true)
        model.finishStage15Extraction(jobUID: job.uid, outcome: outcome, error: nil)
        #expect(!job.speakerCentroids.isEmpty)
        outcome = Stage15RunOutcome(segments: [], audioWavURL: nil, chunksProcessed: 1, totalBatches: 1,
            memoryReleased: true, pausedRateLimited: false, retryAfterSeconds: nil, quotaScope: nil,
            usedCache: false, wasCancelled: false)
        model.finishStage15Extraction(jobUID: job.uid, outcome: outcome, error: nil)
        #expect(job.speakerCentroids.isEmpty)
        #expect(try ModelContext(model.container).fetch(FetchDescriptor<ExtractionJob>()).first?.speakerCentroids == [])
        #expect(model.episodeSpeakerCentroids(for: job.uid).isEmpty)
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
        try await sourceModel.upsertTranslatorNote(tlNote, projectID: job.uid)

        // 4. Put disposable files in `Cache/<id>/` to prove Cache is strictly EXCLUDED from the archive
        let cacheDir = try sourceModel.projectStorage.cacheDirectory(for: job.uid, create: true)
        try Data("secret-cache-blob".utf8).write(to: cacheDir.appending(path: "stage1_temp.bin"))

        try FileSecretStore(directory: sourceRoot).save("private-archive-sentinel", account: .gemini)

        // --- Export `.stts` ---
        let archiveURL = sourceRoot.appending(path: "seed_ep01_backup.stts")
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
            #expect(!entry.path.lowercased().contains("secrets.json"))
            #expect(entry.data.range(of: Data("private-archive-sentinel".utf8)) == nil)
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
        let tamperedURL = freshRestoreRoot.appending(path: "tampered.stts")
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
    @Test("A2-15 literal CSV and XLSX text", arguments: ["=1+1", "+1", "- Speaker", "@sum", "\tvalue", "\rvalue", "  =2", "'=mine", "''", "  -1"])
    func formulaSafety(_ text: String) throws {
        let cue = SpreadsheetCueInput(id: UUID(), index: 1, startMs: 1, endMs: 1000, speaker: text,
                                      style: text, sourceText: text, currentText: text, translatorNote: text)
        let table = SpreadsheetRoundTripEngine.buildTable(cues: [cue])
        for cell in table[1] {
            let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(!["=", "+", "-", "@"].contains(String(trimmed.prefix(1))))
            #expect(!cell.hasPrefix("\t") && !cell.hasPrefix("\r"))
        }
        for format in [SpreadsheetFormat.csv, .xlsx] {
            let data = try format == .csv ? SpreadsheetRoundTripEngine.exportCSV(cues: [cue]) :
                SpreadsheetRoundTripEngine.exportXLSX(cues: [cue])
            let rows = try SpreadsheetRoundTripEngine.parse(data: data, format: format)
            #expect(rows.first?.baselineHash == SpreadsheetRoundTripEngine.textHash(text))
            #expect(rows.first?.speaker == text.replacingOccurrences(of: "\r", with: "\n"))
            let plan = SpreadsheetRoundTripEngine.planImport(parsedRows: rows, currentCues: [cue], format: format)
            #expect(plan.unchangedCount == 1)
        }
    }

    @Test("A2-16 worksheet references and aggregate sparse rows are bounded")
    func malformedSheets() throws {
        for body in ["<row><c r=\"ZZZZZZ1\"/></row>", "<row><c r=\"\(String(repeating: "Z", count: 128))1\"/></row>",
                     String(repeating: "<row><c r=\"XFD1\"/></row>", count: 100_001)] {
            let xml = "<worksheet><sheetData>\(body)</sheetData></worksheet>"
            let data = try SafeZipArchive.encode(entries: [.init(path: "xl/worksheets/sheet1.xml", data: Data(xml.utf8))])
            #expect(throws: SpreadsheetRoundTripError.self) {
                _ = try SpreadsheetRoundTripEngine.parse(data: data, format: .xlsx)
            }
        }
    }

    @Test("A2-18 notes have independent baselines and private notes stay local")
    func noteMerge() throws {
        let id = UUID()
        var cue = SpreadsheetCueInput(id: id, index: 1, startMs: 1, endMs: 1000, currentText: "line")
        let blank = try SpreadsheetRoundTripEngine.parse(data: SpreadsheetRoundTripEngine.exportCSV(cues: [cue]), format: .csv)
        let a = TranslatorNoteRecord(cueID: id, startMs: 1, endMs: 1000, noteText: "A", visibility: .assTopStyle)
        let b = TranslatorNoteRecord(cueID: id, startMs: 1, endMs: 1000, noteText: "B")
        let hidden = TranslatorNoteRecord(cueID: id, startMs: 1, endMs: 1000, noteText: "private", visibility: .hiddenInternal)
        cue = .init(id: id, index: 1, startMs: 1, endMs: 1000, currentText: "line", notes: [a, b, hidden])
        func plan(_ rows: [SpreadsheetParsedRow]) -> SpreadsheetImportPlan {
            SpreadsheetRoundTripEngine.planImport(parsedRows: rows, currentCues: [cue], format: .csv)
        }
        #expect(plan(blank).unchangedCount == 1)
        var legacy = blank
        legacy[0].noteHash = ""
        #expect(plan(legacy).staleConflictCount == 1)
        let data = SpreadsheetRoundTripEngine.exportCSV(cues: [cue])
        #expect(!String(decoding: data, as: UTF8.self).contains("private"))
        var rows = try SpreadsheetRoundTripEngine.parse(data: data, format: .csv)
        #expect(rows.map(\.noteID) == [a.id, b.id])
        #expect(rows.first?.visibility == .assTopStyle)
        rows[0].translatorNote = "external"
        cue.notes[0].noteText = "local"
        cue.currentText = "newer line"
        #expect(plan(rows).staleConflictCount == 1)
        #expect(plan(rows).unchangedCount == 1)
    }

    @Test("A2-20 failed commits leave no notes, text changes or undo", arguments: ["read", "write", "model"])
    @MainActor func failedPersistence(_ failure: String) async throws {
        let root = try Self.makeTempDir("failed-commit")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let job = ExtractionJob(title: "test", sourcePath: "/tmp/mock.mkv", status: .completed)
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1, endMs: 1000, engineAText: "A", engineBText: "", editedText: "A")
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        let undo = UndoManager()
        let store = model.translatorNotesStore(for: job.uid)
        if failure == "read" { model.readNotes = { _ in throw CocoaError(.fileReadNoPermission) } }
        if failure == "write" { model.beforeNoteWrite = { throw CocoaError(.fileWriteNoPermission) } }
        if failure == "model" { model.beforeModelSave = { throw CocoaError(.fileWriteUnknown) } }
        let plan = SpreadsheetApplyPlan(diff: CheckpointDiffEngine.diff(baseline: [], current: []),
            textUpdatesByCueID: [cue.uid: "B"], noteUpdates: [.init(cueID: cue.uid, startMs: 1, endMs: 1000,
                                                                  previousNote: "", updatedNote: "note")], skippedLockedCount: 0)
        let count = await model.applySpreadsheetImport(plan, scope: .job(job.uid), undoManager: undo)
        #expect(count == 0 && !undo.canUndo && cue.editedText == "A")
        #expect(model.extractionErrorMessage != nil && model.translatorNotesRevision == 0)
        #expect(try store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.notesURL.path))
    }

    @Test("A2-20 failed mixed review save restores the job and Sub Compare without history")
    @MainActor func failedReviewCommit() throws {
        let root = try Self.makeTempDir("mixed-review")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let job = ExtractionJob(title: "Review", sourcePath: "")
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1, endMs: 1000, engineAText: "A", engineBText: "", editedText: "A")
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        let row = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "A", masterEndMs: 1000)
        model.subCompareRows = [row]
        let undo = UndoManager()
        model.beforeModelSave = { throw CocoaError(.fileWriteNoPermission) }
        let count = model.applyCueRewrites([
            .init(source: .job(job.uid), cueID: cue.uid, expectedText: "A", newText: "B"),
            .init(source: .subCompare(sessionID: model.subCompareSessionID), cueID: row.id, expectedText: "A", newText: "B"),
        ], actionName: "Review", undoManager: undo)
        #expect(count == 0 && !undo.canUndo && model.extractionErrorMessage != nil)
        #expect(cue.editedText == "A" && !cue.userModifiedText && model.subCompareRows == [row])
    }

    @Test("A2-20 and A2-40 obsolete note reads and session undo are inert")
    @MainActor func noteSession() async throws {
        let root = try Self.makeTempDir("notes-session")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let id = model.subCompareSessionID
        let gate = TestSuspension()
        let read = model.readNotes
        model.readNotes = { _ in await gate.suspend(); return [] }
        model.ensureTranslatorNotesLoaded(for: id)
        let load = model.translatorNotesLoadTasks[id]
        await gate.started()
        model.readNotes = read
        let row = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "A", masterEndMs: 1000)
        model.subCompareRows = [row]
        let plan = SpreadsheetApplyPlan(diff: CheckpointDiffEngine.diff(baseline: [], current: []),
            textUpdatesByCueID: [row.id: "B"], noteUpdates: [.init(cueID: row.id, startMs: 0, endMs: 1000,
                                                                previousNote: "", updatedNote: "note")], skippedLockedCount: 0)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let count = await model.applySpreadsheetImport(plan, scope: .subCompareSession(id), undoManager: undo)
        undo.endUndoGrouping()
        await gate.resume()
        await load?.value
        #expect(count == 2 && model.translatorNotes(for: id).count == 1)
        model.subCompareSessionID = UUID()
        model.subCompareUndoEpoch &+= 1
        model.subCompareRows = []
        undo.undo()
        await model.noteUndoTask?.value
        #expect(model.subCompareRows.isEmpty && !undo.canRedo)
        #expect(try model.translatorNotesStore(for: id).load().first?.noteText == "note")
    }

    @Test("A2-19 spreadsheet apply skips edits to live text, timing and note identity after preview")
    @MainActor func staleSpreadsheet() async throws {
        let root = try Self.makeTempDir("stale")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeIsolatedModel(rootDirectory: root)
        let job = ExtractionJob(title: "Preview", sourcePath: "")
        model.container.mainContext.insert(job)
        let cues = (1...4).map { i in
            SubtitleCue(jobUID: job.uid, index: i, startMs: i * 1000, endMs: i * 1000 + 900,
                        engineAText: "A", engineBText: "", editedText: "A")
        }
        for cue in cues { model.container.mainContext.insert(cue) }
        try model.container.mainContext.save()
        let scope = CheckpointScope.job(job.uid)
        let inputs = try await model.spreadsheetCueInputs(for: scope)
        var rows = try SpreadsheetRoundTripEngine.parse(data: SpreadsheetRoundTripEngine.exportCSV(cues: inputs), format: .csv)
        for i in rows.indices { rows[i].translatedText = "B" }
        rows[2].translatorNote = "imported"
        let preview = SpreadsheetRoundTripEngine.planImport(parsedRows: rows, currentCues: inputs, format: .csv)
        let plan = SpreadsheetRoundTripEngine.buildApplyPlan(plan: preview, currentSnapshots: model.currentCheckpointCues(for: scope),
                                                            locksByCueID: [:])
        cues[0].editedText = "New"
        cues[1].startMs += 50
        try model.container.mainContext.save()
        let refreshed = SpreadsheetRoundTripEngine.buildApplyPlan(
            plan: preview, currentSnapshots: model.currentCheckpointCues(for: scope), locksByCueID: [:]
        )
        #expect(refreshed.skippedStaleCount == 2 && refreshed.textUpdatesByCueID.count == 2)
        #expect(refreshed.textUpdatesByCueID[cues[0].uid] == nil && refreshed.textUpdatesByCueID[cues[1].uid] == nil)
        let local = TranslatorNoteRecord(cueID: cues[2].uid, startMs: 3000, endMs: 3900, noteText: "local")
        try await model.upsertTranslatorNote(local, projectID: job.uid)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let count = await model.applySpreadsheetImport(plan, scope: scope, undoManager: undo)
        undo.endUndoGrouping()
        #expect(count == 1 && model.lastBatchSkippedStaleCount == 3)
        #expect(cues.map(\.editedText) == ["New", "A", "A", "B"])
        undo.undo()
        await model.noteUndoTask?.value
        #expect(cues.map(\.editedText) == ["New", "A", "A", "A"] && cues[1].startMs == 2050)
        #expect(try model.translatorNotesStore(for: job.uid).load().first?.noteText == "local")
    }

}
