import Foundation
import SQLite3
import Testing
@testable import MultiLockOnSystemKit

@Suite("Milestone 19s (S-135) — MOSS Mapping, Pre-Export QC, SRT/VTT Dedup, SwiftData Backup & Helium Tier")
struct Milestone19sKitTests {

    // MARK: - 1. MOSS [Sxx] Speaker Mapping

    @Test("Canonical MOSS tag normalization, discovery, natural sorting, re-mapping, and lock respect")
    func mossSpeakerDiscoveryMappingAndLocks() {
        #expect(MOSSSpeakerMappingEngine.canonicalTag(for: "S01") == "[S01]")
        #expect(MOSSSpeakerMappingEngine.canonicalTag(for: "[S02]") == "[S02]")
        #expect(MOSSSpeakerMappingEngine.canonicalTag(for: "[[s10]]") == "[S10]")
        #expect(MOSSSpeakerMappingEngine.canonicalTag(for: "Setsuna") == nil)
        #expect(MOSSSpeakerMappingEngine.isUnresolvedTag("[S01]"))
        #expect(!MOSSSpeakerMappingEngine.isUnresolvedTag("Setsuna"))
        #expect(MOSSSpeakerMappingEngine.embeddedTags(in: "[S10] & [S02]") == ["[S02]", "[S10]"])

        let setsuna = CharacterSheetEntry(
            canonicalName: "Setsuna",
            dialogueStyleOverride: CharacterDialogueStyleOverride(primaryColorHex: "#38BDF8")
        )
        let lockon = CharacterSheetEntry(canonicalName: "Lockon")
        let sheet = ShowCharacterSheet(characters: [setsuna, lockon])

        let c1 = MOSSSpeakerCueSnapshot(id: UUID(), index: 1, startMs: 1_000, endMs: 3_000, text: "Target locked.", speakerLabel: "[S01]")
        let c2 = MOSSSpeakerCueSnapshot(id: UUID(), index: 2, startMs: 3_500, endMs: 5_000, text: "Locked cue.", speakerLabel: "S01", locks: .text)
        let c3 = MOSSSpeakerCueSnapshot(id: UUID(), index: 3, startMs: 5_500, endMs: 7_500, text: "Roger that.", speakerLabel: "[S02]", locks: .timing)
        let c4 = MOSSSpeakerCueSnapshot(id: UUID(), index: 4, startMs: 8_000, endMs: 9_000, text: "Sign text", speakerLabel: "[S01]", isSign: true)

        let songLine1 = ImportedKaraokeLine(event: KaraokeScriptEvent(startMs: 10_000, endMs: 14_000, style: "OP", actor: "[S01]", text: "{\\kf100}Hi{\\kf100}kari"))
        let songLine2 = ImportedKaraokeLine(event: KaraokeScriptEvent(startMs: 15_000, endMs: 19_000, style: "OP", actor: "[S01] & [S02]", text: "{\\kf100}So{\\kf100}ra"))
        let songBlock = ImportedKaraokeBlock(
            name: "OP",
            section: .op,
            scriptInfo: ["PlayResX: 1920", "PlayResY: 1080"],
            styles: ["Style: OP,Arial,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1"],
            lines: [songLine1, songLine2],
            cast: KaraokeVocalistCast(profiles: [
                KaraokeVocalistStyleProfile(name: "[S01]", role: .lead),
            ])
        )

        let discovered = MOSSSpeakerMappingEngine.discoverSpeakers(cues: [c1, c2, c3, c4], songBlocks: [songBlock])
        #expect(discovered.map(\.canonicalTag) == ["[S01]", "[S02]"])
        #expect(discovered[0].cueCount == 2)
        #expect(discovered[0].lockedCueCount == 1)
        #expect(discovered[0].songBlockLineCount >= 2)

        // Bulk apply: [S01] -> Setsuna (Character Sheet), [S02] -> Commander (Custom)
        let mappings = [
            MOSSSpeakerMappingEntry(canonicalTag: "[S01]", target: .character(id: setsuna.id, name: setsuna.canonicalName)),
            MOSSSpeakerMappingEntry(canonicalTag: "[S02]", target: .custom(name: "Commander")),
        ]
        let plan = MOSSSpeakerMappingEngine.planBulkApply(
            mappings: mappings,
            cues: [c1, c2, c3, c4],
            songBlocks: [songBlock],
            songLineLocks: [songBlock.id: [songLine2.id: .text]],
            characterSheet: sheet
        )

        #expect(plan.cueUpdates.count == 2)
        #expect(plan.skippedLockedCueCount == 1) // c2 locked
        #expect(plan.cueUpdates.first(where: { $0.cueID == c1.id }) == .init(cueID: c1.id, newSpeakerLabel: "Setsuna", preservedRawTag: "[S01]"))
        #expect(plan.cueUpdates.first(where: { $0.cueID == c3.id }) == .init(cueID: c3.id, newSpeakerLabel: "Commander", preservedRawTag: "[S02]"))

        // Song block: songLine1 updated & vocalist renamed with sourceSpeakerTag preserved; locked songLine2 skipped.
        #expect(plan.vocalistUpdates.count == 1)
        #expect(plan.skippedLockedSongLineCount == 1)
        let updatedBlock = plan.vocalistUpdates[0].updatedBlock
        #expect(updatedBlock.lines[0].event.actor == "Setsuna")
        #expect(updatedBlock.lines[0].rawActorTag == "[S01]")
        #expect(updatedBlock.lines[1].event.actor == "[S01] & [S02]") // locked song line untouched
        let updatedProfile = updatedBlock.cast?.profiles.first
        #expect(updatedProfile?.name == "Setsuna")
        #expect(updatedProfile?.sourceSpeakerTag == "[S01]")
        #expect(updatedProfile?.characterID == setsuna.id)
        #expect(updatedProfile?.style.primaryHex == "#38BDF8")

        // Re-mapping after initial apply still matches c1 via preserved rawSpeakerTag == "[S01]"!
        let c1Mapped = MOSSSpeakerCueSnapshot(
            id: c1.id, index: 1, startMs: 1_000, endMs: 3_000, text: c1.text,
            speakerLabel: "Setsuna", rawSpeakerTag: "[S01]"
        )
        let remapPlan = MOSSSpeakerMappingEngine.planBulkApply(
            mappings: [MOSSSpeakerMappingEntry(canonicalTag: "[S01]", target: .character(id: lockon.id, name: lockon.canonicalName))],
            cues: [c1Mapped],
            songBlocks: [updatedBlock],
            characterSheet: sheet
        )
        #expect(remapPlan.cueUpdates == [.init(cueID: c1.id, newSpeakerLabel: "Lockon", preservedRawTag: "[S01]")])
        #expect(remapPlan.vocalistUpdates.first?.updatedBlock.cast?.profiles.first?.name == "Lockon")
        #expect(remapPlan.vocalistUpdates.first?.updatedBlock.cast?.profiles.first?.sourceSpeakerTag == "[S01]")
    }

    // MARK: - 2. Pre-Export & Karaoke QC Gate

    @Test("PreExportQCEngine catches over-budget karaoke lines, >10 blur, animated vector clip, missing fonts, overlaps, empty/zero cues, unresolved [Sxx], and out-of-order timestamps")
    func preExportQCDetectsAllViolations() {
        // Build an ASS script with >5,000 karaoke events on one line, \blur14, and \t(\clip(m ...))
        var assLines = [
            "[Script Info]",
            "ScriptType: v4.00+",
            "PlayResX: 1920",
            "PlayResY: 1080",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Karaoke-Romaji,CustomSongFont,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
        ]
        for i in 0..<5_005 {
            let tag = i == 0 ? "{\\blur14\\t(0,200,\\clip(m 0 0 l 100 0 100 100 0 100))}" : "{\\p1\\an5\\pos(100,100)}"
            assLines.append("Dialogue: 0,0:00:01.00,0:00:04.00,Karaoke-Romaji,,0,0,0,fx,\(tag)m 0 0 l 4 4")
        }
        let badASS = assLines.joined(separator: "\n")

        let cues = [
            PreExportQCCueInput(id: UUID(), index: 1, startMs: 5_000, endMs: 7_000, text: "Hello there.", speakerLabel: "[S01]"),
            PreExportQCCueInput(id: UUID(), index: 2, startMs: 3_000, endMs: 4_000, text: "Out of order."),
            PreExportQCCueInput(id: UUID(), index: 3, startMs: 8_000, endMs: 8_000, text: "Zero duration."),
            PreExportQCCueInput(id: UUID(), index: 4, startMs: 9_000, endMs: 10_000, text: "   "),
            PreExportQCCueInput(id: UUID(), index: 5, startMs: 12_000, endMs: 16_000, text: "kimi no koe", song: SongTag(section: .op, isKaraoke: true)),
            PreExportQCCueInput(id: UUID(), index: 6, startMs: 15_000, endMs: 18_000, text: "hibiku yoru", song: SongTag(section: .op, isKaraoke: true)),
        ]

        let strictFontSamples = [
            RenderedInspectionSampleInput(
                timestampMs: 2_000,
                fontDiagnostics: [
                    RenderedFontDiagnosticObservation(
                        requestedFont: "CustomSongFont",
                        resolvedFont: nil,
                        isFallback: true,
                        missingCharacters: ["♪"],
                        confidence: .authoritativeLibass
                    ),
                ]
            ),
        ]

        let report = PreExportQCEngine.analyze(
            PreExportQCInput(
                cues: cues,
                assScript: badASS,
                strictFontPassSamples: strictFontSamples,
                requireSelfContainedFonts: true
            )
        )

        #expect(report.fontCheckRan)
        #expect(report.hasErrors)
        #expect(report.issues(in: .karaokeEventBudget).contains { $0.severity == .error })
        #expect(report.issues(in: .karaokeLibassParity).contains { $0.severity == .error && $0.title.contains("blur") })
        #expect(report.issues(in: .karaokeLibassParity).contains { $0.severity == .error && $0.title.contains("vector") })
        #expect(report.issues(in: .fontAttachments).contains { $0.severity == .error && $0.title.contains("CustomSongFont") })
        #expect(report.issues(in: .karaokeOverlap).contains { $0.severity == .warning })
        #expect(report.issues(in: .emptyOrZeroDuration).count == 2)
        #expect(report.issues(in: .unresolvedSpeakerTag).contains { $0.severity == .warning && $0.title.contains("[S01]") })
        #expect(report.issues(in: .outOfOrderTimestamps).contains { $0.severity == .warning })
    }

    @Test("PreExportQCEngine stays clean on valid ASS, rectangular \\t(\\clip), dual-row karaoke, and resolved fonts")
    func preExportQCCleanPayload() {
        let goodASS = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,Setsuna,0,0,0,,{\\blur6\\t(0,200,\\clip(0,0,100,100))}Clean line
        """

        let dualRow = KaraokeLineChoreography(staging: .dualRowStaging)
        var style = KaraokeStyle()
        style.animation = KaraokeAnimation(choreography: dualRow)
        let k1 = CueKaraoke(evenly: "kimi no koe", durationMs: 4_000, tagStyle: .kf, style: style)
        let k2 = CueKaraoke(evenly: "hibiku yoru", durationMs: 4_000, tagStyle: .kf, style: style)

        let cues = [
            PreExportQCCueInput(id: UUID(), index: 1, startMs: 1_000, endMs: 3_000, text: "Clean line", speakerLabel: "Setsuna"),
            PreExportQCCueInput(id: UUID(), index: 2, startMs: 10_000, endMs: 14_000, text: "kimi no koe", karaoke: k1),
            PreExportQCCueInput(id: UUID(), index: 3, startMs: 13_000, endMs: 17_000, text: "hibiku yoru", karaoke: k2),
        ]
        let cleanFonts = [
            RenderedInspectionSampleInput(
                timestampMs: 2_000,
                fontDiagnostics: [
                    RenderedFontDiagnosticObservation(requestedFont: "Arial", resolvedFont: "Arial", isFallback: false, confidence: .authoritativeLibass),
                ]
            ),
        ]

        let report = PreExportQCEngine.analyze(
            PreExportQCInput(cues: cues, assScript: goodASS, strictFontPassSamples: cleanFonts)
        )
        #expect(report.isClean)
        #expect(report.fontCheckRan)
    }

    // MARK: - 3. SRT & VTT Deduplication Fix (with ASSExporter Byte Parity)

    @Test("SRTExporter and VTTExporter merge overlapping identical cues cleanly with monotonic timestamps while preserving back-to-back and gapped repeats")
    func srtAndVttDeduplicationEdgeCases() {
        let cues: [ExportableSubtitleCue] = [
            // 19z: a repeat that starts when the first one ends was written on purpose -> two cues
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Target acquired."),
            ExportableSubtitleCue(index: 2, startMs: 3_000, endMs: 5_000, text: "Target acquired."),
            // Overlapping identical cue -> merge into the second one, 3.000..5.500
            ExportableSubtitleCue(index: 3, startMs: 4_800, endMs: 5_500, text: "Target acquired."),
            // Exact duplicate with a distinct gap afterwards -> keep separate later utterance
            ExportableSubtitleCue(index: 4, startMs: 9_000, endMs: 10_500, text: "Target acquired."),
            ExportableSubtitleCue(index: 5, startMs: 9_000, endMs: 10_500, text: "Target acquired."),
            // Interleaved overlapping identical cues -> merge without breaking monotonic order
            ExportableSubtitleCue(index: 6, startMs: 12_000, endMs: 15_000, zone: .top, text: "{\\pos(960,100)}SECTOR 07"),
            ExportableSubtitleCue(index: 7, startMs: 13_000, endMs: 14_000, zone: .bottom, text: "Hold position!"),
            ExportableSubtitleCue(index: 8, startMs: 14_500, endMs: 16_500, zone: .top, text: "{\\pos(962,100)}SECTOR 07"),
        ]

        let srt = SRTExporter.render([cues[0], cues[1], cues[2], cues[3], cues[4]])
        let srtBlocks = srt.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n\n")
        #expect(srtBlocks == [
            "1\n00:00:01,000 --> 00:00:03,000\nTarget acquired.",
            "2\n00:00:03,000 --> 00:00:05,500\nTarget acquired.",
            "3\n00:00:09,000 --> 00:00:10,500\nTarget acquired.",
        ])

        let vtt = VTTExporter.render(cues)
        #expect(vtt.hasPrefix("WEBVTT\n\n"))
        #expect(vtt.contains("00:00:01.000 --> 00:00:03.000\nTarget acquired."))
        #expect(vtt.contains("00:00:03.000 --> 00:00:05.500\nTarget acquired."))
        #expect(vtt.contains("00:00:09.000 --> 00:00:10.500\nTarget acquired."))
        // Interleaved top sign cues whose ASS \pos tags stripped to identical text merged to 12.000..16.500!
        #expect(vtt.contains("00:00:12.000 --> 00:00:16.500 line:10%\nSECTOR 07"))
        #expect(vtt.contains("00:00:13.000 --> 00:00:14.000\nHold position!"))
        // Only 5 cues total in VTT (1.0..3.0, 3.0..5.5, 9.0..10.5, 12.0..16.5, 13.0..14.0) in monotonic start order.
        let vttBlocks = vtt.replacingOccurrences(of: "WEBVTT\n\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n\n")
        #expect(vttBlocks.count == 5)

        // Different VTT alignment (top vs bottom) with same text does NOT collapse.
        let topBottom = VTTExporter.render([
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, zone: .bottom, text: "Echo"),
            ExportableSubtitleCue(index: 2, startMs: 2_000, endMs: 4_000, zone: .top, text: "Echo"),
        ])
        #expect(topBottom.contains("00:00:01.000 --> 00:00:03.000\nEcho"))
        #expect(topBottom.contains("00:00:02.000 --> 00:00:04.000 line:10%\nEcho"))
    }

    // MARK: - 4. SwiftData Pre-Open Backup Rotation & Corrupted-Store Recovery

    private static func createSampleSQLiteStore(at url: URL, marker: String, enableWAL: Bool = true) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
            throw SwiftDataBackupError.invalidSQLiteStore(url.path)
        }
        defer { sqlite3_close(db) }
        if enableWAL {
            sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil)
        }
        sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS kv (k TEXT PRIMARY KEY, v TEXT);", nil, nil, nil)
        let sql = "INSERT OR REPLACE INTO kv (k, v) VALUES ('marker', '\(marker)');"
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private static func readSampleSQLiteMarker(at url: URL) throws -> String {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            throw SwiftDataBackupError.invalidSQLiteStore(url.path)
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT v FROM kv WHERE k = 'marker';", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SwiftDataBackupError.invalidSQLiteStore(url.path)
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) else {
            throw SwiftDataBackupError.invalidSQLiteStore(url.path)
        }
        return String(cString: cStr)
    }

    @Test("SwiftDataBackupManager rotates the last 5 valid pre-open backups outside Cache/ and recovers corrupted stores without wiping user data")
    func swiftDataBackupRotationAndCorruptedRecovery() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-19s-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appending(component: "default.store", directoryHint: .notDirectory)
        let backupsDir = SwiftDataBackupManager.defaultBackupsDirectory(for: storeURL)
        #expect(!backupsDir.path.contains("/Cache/"))

        // Create 7 successive valid pre-open backups; only the newest 5 should survive rotation.
        let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
        for step in 1...7 {
            try Self.createSampleSQLiteStore(at: storeURL, marker: "rev-\(step)", enableWAL: true)
            let created = try SwiftDataBackupManager.createPreOpenBackup(
                of: storeURL,
                backupsDirectory: backupsDir,
                maxBackups: 5,
                now: baseDate.addingTimeInterval(Double(step) * 60)
            )
            #expect(created != nil)
        }

        let valid = SwiftDataBackupManager.listValidBackups(in: backupsDir, storeFilename: "default.store")
        #expect(valid.count == 5)
        #expect(try Self.readSampleSQLiteMarker(at: valid[0].storeFileURL) == "rev-7")
        #expect(try Self.readSampleSQLiteMarker(at: valid[4].storeFileURL) == "rev-3")

        // Corrupt primary store and ensure a pre-open backup attempt does NOT overwrite good backups.
        let corruptPayload = Data("NOT A VALID SQLITE DATABASE 19S".utf8)
        try corruptPayload.write(to: storeURL, options: .atomic)
        let skipped = try SwiftDataBackupManager.createPreOpenBackup(of: storeURL, backupsDirectory: backupsDir)
        #expect(skipped == nil)
        #expect(SwiftDataBackupManager.listValidBackups(in: backupsDir, storeFilename: "default.store").count == 5)

        // Open-or-recover quarantines the corrupted store (preserving its exact bytes!) and restores rev-7.
        let recovered = try SwiftDataBackupManager.openOrRecover(
            storeURL: storeURL,
            backupsDirectory: backupsDir
        ) { targetURL -> String in
            try Self.readSampleSQLiteMarker(at: targetURL)
        }

        #expect(recovered.container == "rev-7")
        guard case .restoredFromBackup(let backup, let quarantine)? = recovered.recovery else {
            Issue.record("Expected restoredFromBackup recovery outcome")
            return
        }
        #expect(backup.id == valid[0].id)
        let quarantinedFile = quarantine.quarantinedDirectoryURL.appending(component: "default.store")
        #expect(try Data(contentsOf: quarantinedFile) == corruptPayload)

        // User-triggered restore to an older backup (rev-3) quarantines current store first.
        let userQuarantine = try SwiftDataBackupManager.restoreBackup(
            valid[4],
            to: storeURL,
            backupsDirectory: backupsDir
        )
        #expect(userQuarantine != nil)
        #expect(try Self.readSampleSQLiteMarker(at: storeURL) == "rev-3")
    }

    // MARK: - 5. Helium Tier Badge Model Contract

    @Test("HostedModelDescriptor and GeminiModelDescriptor surface the Helium tier badge cleanly without changing Free API pricingTier")
    func heliumTierBadgeDescriptor() {
        let helium = HostedModelDescriptor(id: GeminiModelCatalog.heliumModelID)
        #expect(helium.pricingTier == .optionalFreeAPI)
        #expect(helium.tierBadgeTitle == "Helium")
        #expect(helium.isHeliumTier)

        let prefixed = HostedModelDescriptor(id: "models/gemini-helium")
        #expect(prefixed.tierBadgeTitle == "Helium")
        #expect(prefixed.pricingTier == .optionalFreeAPI)

        let legacyAlias = HostedModelDescriptor(id: "gemini-4-hydrogen")
        #expect(legacyAlias.tierBadgeTitle == "Helium")
        #expect(legacyAlias.pricingTier == .optionalFreeAPI)

        let local = HostedModelDescriptor(id: "gemini-helium", local: true)
        #expect(local.pricingTier == .localFree)
        #expect(local.tierBadgeTitle == nil)

        let neon = HostedModelDescriptor(id: "gemini-4-neon")
        #expect(neon.pricingTier == .paidOnly)
        #expect(neon.tierBadgeTitle == nil)

        let catalogModel = GeminiModelDescriptor(id: GeminiModelCatalog.heliumModelID)
        #expect(catalogModel.tierBadgeTitle == "Helium")
    }
}
