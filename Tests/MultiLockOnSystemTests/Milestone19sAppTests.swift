import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@MainActor
@Suite("Milestone 19s (S-135) — MOSS Mapping Undo, Strict Font QC, Archive Flush, Backup Recovery, Sheet ⌘Z & Helium Badge", .serialized)
struct Milestone19sAppTests {

    private static func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "mls-19s-app-\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func makeModel(assetsRoot: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: assetsRoot)
    }

    // MARK: - 1. MOSS [Sxx] Bulk Apply + Re-Map + Atomic ⌘Z Undo + Cue Locks

    @Test("MOSS speaker bulk-apply updates cues and Song Block vocalists atomically, respects CueLockFlags, preserves raw [Sxx] for re-mapping, and undoes/redoes in one ⌘Z step")
    func mossSpeakerBulkApplyAtomicUndoAndRemap() throws {
        let root = try Self.makeTempDir("moss-undo")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeModel(assetsRoot: root)

        let undo = UndoManager()
        undo.groupsByEvent = false

        let setsuna = CharacterSheetEntry(canonicalName: "Setsuna")
        let lockon = CharacterSheetEntry(canonicalName: "Lockon")
        let preset = ShowPreset(name: "Celestial Show", sourceLanguage: "jpn")
        preset.characterSheet = ShowCharacterSheet(characters: [setsuna, lockon])
        model.container.mainContext.insert(preset)

        let job = ExtractionJob(title: "EP01", sourcePath: "/nonexistent/ep01.mkv", presetUID: preset.uid, presetName: preset.name)
        model.container.mainContext.insert(job)

        let cue1 = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000, engineAText: "Moving out.", engineBText: "Moving out.", editedText: "Moving out.")
        cue1.sttSpeakerLabel = "[S01]"
        let cue2Locked = SubtitleCue(jobUID: job.uid, index: 2, startMs: 4_000, endMs: 6_000, engineAText: "Stay put.", engineBText: "Stay put.", editedText: "Stay put.")
        cue2Locked.sttSpeakerLabel = "[S01]"
        cue2Locked.cueLocks = .text
        let cue3 = SubtitleCue(jobUID: job.uid, index: 3, startMs: 7_000, endMs: 9_000, engineAText: "Copy.", engineBText: "Copy.", editedText: "Copy.")
        cue3.sttSpeakerLabel = "[S02]"
        for cue in [cue1, cue2Locked, cue3] { model.container.mainContext.insert(cue) }
        try model.container.mainContext.save()

        let songLine = ImportedKaraokeLine(event: KaraokeScriptEvent(startMs: 10_000, endMs: 14_000, style: "OP", actor: "[S01]", text: "{\\kf100}Hi{\\kf100}kari"))
        let song = ImportedKaraokeBlock(
            name: "OP",
            section: .op,
            scriptInfo: ["PlayResX: 1920", "PlayResY: 1080"],
            styles: ["Style: OP,Arial,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1"],
            lines: [songLine],
            cast: KaraokeVocalistCast(profiles: [KaraokeVocalistStyleProfile(name: "[S01]", role: .lead)])
        )
        model.putKaraokeSongs([song], of: job.uid)

        // Apply 1: [S01] -> Setsuna, [S02] -> Custom "Bridge"
        undo.beginUndoGrouping()
        let first = model.applyMOSSSpeakerMappings(
            [
                MOSSSpeakerMappingEntry(canonicalTag: "[S01]", target: .character(id: setsuna.id, name: setsuna.canonicalName)),
                MOSSSpeakerMappingEntry(canonicalTag: "[S02]", target: .custom(name: "Bridge")),
            ],
            forJobUID: job.uid,
            presetUID: preset.uid,
            undoManager: undo
        )
        undo.endUndoGrouping()

        #expect(first.updatedCueCount == 2)
        #expect(first.skippedLockedCueCount == 1)
        #expect(first.updatedSongBlockCount == 1)
        #expect(cue1.sttSpeakerLabel == "Setsuna")
        #expect(cue1.sttRawSpeakerTag == "[S01]")
        #expect(cue2Locked.sttSpeakerLabel == "[S01]")
        #expect(cue3.sttSpeakerLabel == "Bridge")
        #expect(cue3.sttRawSpeakerTag == "[S02]")
        #expect(model.karaokeSongs(of: job.uid).first?.cast?.profiles.first?.name == "Setsuna")
        #expect(model.karaokeSongs(of: job.uid).first?.lines.first?.event.actor == "Setsuna")

        // Apply 2 (re-mapping via preserved raw [S01]): [S01] -> Lockon
        undo.beginUndoGrouping()
        let remap = model.applyMOSSSpeakerMappings(
            [
                MOSSSpeakerMappingEntry(canonicalTag: "[S01]", target: .character(id: lockon.id, name: lockon.canonicalName)),
                MOSSSpeakerMappingEntry(canonicalTag: "[S02]", target: .custom(name: "Bridge")),
            ],
            forJobUID: job.uid,
            presetUID: preset.uid,
            undoManager: undo
        )
        undo.endUndoGrouping()

        #expect(remap.updatedCueCount == 1)
        #expect(cue1.sttSpeakerLabel == "Lockon")
        #expect(cue1.sttRawSpeakerTag == "[S01]")
        #expect(model.karaokeSongs(of: job.uid).first?.cast?.profiles.first?.name == "Lockon")

        // Undo re-map -> back to Setsuna
        undo.undo()
        #expect(cue1.sttSpeakerLabel == "Setsuna")
        #expect(model.karaokeSongs(of: job.uid).first?.cast?.profiles.first?.name == "Setsuna")

        // Undo initial bulk apply -> single atomic ⌘Z restores cues AND Song Block vocalists!
        undo.undo()
        #expect(cue1.sttSpeakerLabel == "[S01]")
        #expect(cue1.sttRawSpeakerTag == "")
        #expect(cue3.sttSpeakerLabel == "[S02]")
        #expect(model.karaokeSongs(of: job.uid).first?.cast?.profiles.first?.name == "[S01]")
        #expect(model.karaokeSongs(of: job.uid).first?.lines.first?.event.actor == "[S01]")

        // Redo restores Setsuna + Bridge atomically
        undo.redo()
        #expect(cue1.sttSpeakerLabel == "Setsuna")
        #expect(cue3.sttSpeakerLabel == "Bridge")
        #expect(model.karaokeSongs(of: job.uid).first?.cast?.profiles.first?.name == "Setsuna")
    }

    // MARK: - 2. Strict inspectASS(allowSystemFontFallback: false) Missing Font Detection

    @Test("PreExportQCRunner detects missing font attachments via PsychoFrame inspectASS(allowSystemFontFallback: false)")
    func preExportQCStrictFontCheck() async throws {
        let missingFontASS = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1280
        PlayResY: 720
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,MissingAnimeFont19s,48,&H00FFFFFF,&H000088EF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Missing font attachment test
        """

        let report = try await PreExportQCRunner.evaluate(
            cues: [PreExportQCCueInput(index: 1, startMs: 1_000, endMs: 3_000, text: "Missing font attachment test")],
            assScript: missingFontASS,
            importedKaraokeBlocks: [],
            globalTimingOffsetMs: 0,
            canvasWidth: 1280,
            canvasHeight: 720,
            fontPaths: [],
            requireSelfContainedFonts: true,
            runStrictFontPass: true
        )

        #expect(report.fontCheckRan)
        #expect(report.issues(in: .fontAttachments).contains { $0.severity == .error && $0.title.contains("MissingAnimeFont19s") })
    }

    // MARK: - 3. exportProjectArchive Flushes Pending Debounced Saves

    @Test("exportProjectArchive flushes pending debounced cue edits, Show Preset drafts, and queued session saves before building .stts")
    func exportProjectArchiveFlushesPendingSaves() async throws {
        let root = try Self.makeTempDir("archive-flush")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Self.makeModel(assetsRoot: root)

        let preset = ShowPreset(name: "Original Preset Name", sourceLanguage: "jpn")
        model.container.mainContext.insert(preset)
        let job = ExtractionJob(title: "EP05", sourcePath: "/nonexistent/ep05.mkv", presetUID: preset.uid, presetName: preset.name)
        model.container.mainContext.insert(job)
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000, engineAText: "Old text", engineBText: "Old text", editedText: "Old text")
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()

        // 1. Trigger a 350ms debounced cue edit (do NOT wait 350ms!).
        model.updateCueText(uid: cue.uid, newText: "Freshly edited line before archive")
        #expect(model.pendingCueEdit != nil)

        // 2. Hold an unsaved Show Preset draft edit.
        let draftKey = PresetDrafts.Key(presetUID: preset.uid, field: "name")
        model.presetDrafts.hold(draftKey) {
            preset.name = "Updated Preset Name"
        }
        #expect(model.presetDrafts.hasUnsavedChanges)

        // 3. Enqueue an async karaoke state write on `sessionFiles`.
        let pendingKaraoke = ZGMFXKaraokeState(rawLyrics: "kimi no koe", songStartMs: 10_000, songEndMs: 90_000)
        let store = model.zgmfxStore
        let jobUID = job.uid
        model.sessionFiles.async {
            try? store.saveKaraokeState(pendingKaraoke, jobUID: jobUID)
        }

        // 4. Immediately export `.stts` archive — must flush every pending save!
        let archiveURL = root.appending(component: "EP05.stts", directoryHint: .notDirectory)
        _ = try await model.exportProjectArchive(for: job, to: archiveURL)

        #expect(model.pendingCueEdit == nil)
        #expect(!model.presetDrafts.hasUnsavedChanges)

        // Verify the archived snapshot contains ALL three latest edits.
        let entries = try SafeZipArchive.decode(data: Data(contentsOf: archiveURL))
        let snapshotEntry = try #require(entries.first(where: { $0.path == "snapshot/project_state.json" }))
        let snapshot = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: snapshotEntry.data)

        #expect(snapshot.cues.first?.editedText == "Freshly edited line before archive")
        #expect(snapshot.showPreset?.name == "Updated Preset Name")
        #expect(snapshot.karaokeState?.rawLyrics == "kimi no koe")
    }

    // MARK: - 4. SwiftData Store Pre-Open Backup & Corrupted-Store Recovery

    @Test("Store.makeContainer creates a pre-open backup and automatically recovers real SwiftData records when primary store is corrupted")
    func storeMakeContainerPreOpenBackupAndRecovery() throws {
        let root = try Self.makeTempDir("swiftdata-recover")
        defer { try? FileManager.default.removeItem(at: root) }
        let storeURL = root.appending(component: "MultiLockOnSystem.store", directoryHint: .notDirectory)
        let backupsDir = root.appending(path: "Backups/swiftdata", directoryHint: .isDirectory)

        // 1. Seed a real on-disk SwiftData store.
        do {
            let container = Store.makeContainer(at: storeURL, backupsDirectory: backupsDir)
            let preset = ShowPreset(name: "Survivor Preset", sourceLanguage: "jpn")
            container.mainContext.insert(preset)
            let job = ExtractionJob(title: "Survivor EP01", sourcePath: "/nonexistent/ep01.mkv", presetUID: preset.uid, presetName: preset.name)
            container.mainContext.insert(job)
            try container.mainContext.save()
        }

        // 2. Re-open once to capture a validated pre-open backup.
        do {
            _ = Store.makeContainer(at: storeURL, backupsDirectory: backupsDir)
        }
        let backups = SwiftDataBackupManager.listValidBackups(in: backupsDir, storeFilename: storeURL.lastPathComponent)
        #expect(backups.count == 1)
        #expect(!backupsDir.path.contains("/Cache/"))

        // 3. Corrupt primary store file on disk.
        let garbage = Data(repeating: 0xDE, count: 4096)
        try garbage.write(to: storeURL, options: .atomic)

        // 4. Re-open: must quarantine corrupted bytes and restore Survivor Preset & Job automatically.
        let recoveredContainer = Store.makeContainer(at: storeURL, backupsDirectory: backupsDir)
        guard case .restoredFromBackup(_, let quarantine)? = Store.lastRecoveryOutcome else {
            Issue.record("Expected automatic recovery from pre-open backup")
            return
        }
        let quarantinedCopy = quarantine.quarantinedDirectoryURL.appending(component: storeURL.lastPathComponent)
        #expect(try Data(contentsOf: quarantinedCopy) == garbage)

        let presets = try recoveredContainer.mainContext.fetch(FetchDescriptor<ShowPreset>())
        let jobs = try recoveredContainer.mainContext.fetch(FetchDescriptor<ExtractionJob>())
        #expect(presets.contains { $0.name == "Survivor Preset" })
        #expect(jobs.contains { $0.title == "Survivor EP01" })
    }

    // MARK: - 5. Modal Sheet ⌘Z / ⇧⌘Z Undo Routing

    @Test("SheetUndoRouter routes ⌘Z and ⇧⌘Z to active sheet/parent UndoManager while preserving focused NSTextView typing undo")
    func modalSheetUndoRoutingAndTextFieldPreservation() throws {
        let cmdZ = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: 0, windowNumber: 0, context: nil,
            characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6
        ))
        let shiftCmdZ = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: 0, windowNumber: 0, context: nil,
            characters: "Z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6
        ))
        let plainZ = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil,
            characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6
        ))

        #expect(SheetUndoRouter.action(for: cmdZ) == .undo)
        #expect(SheetUndoRouter.action(for: shiftCmdZ) == .redo)
        #expect(SheetUndoRouter.action(for: plainZ) == nil)

        // Set up an AppKit sheet window hosting SheetUndoKeyBridge.Host and a parent UndoManager.
        let parentUndo = UndoManager()
        parentUndo.groupsByEvent = false
        var counter = 1
        final class CounterBox { var value = 1 }
        let box = CounterBox()
        func setBox(_ next: Int) {
            let prev = box.value
            box.value = next
            parentUndo.beginUndoGrouping()
            parentUndo.registerUndo(withTarget: box) { target in
                setBox(prev)
                _ = target
            }
            parentUndo.endUndoGrouping()
        }
        setBox(2)
        counter = box.value
        #expect(counter == 2)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = SheetUndoKeyBridge.Host()
        host.parentUndoManager = parentUndo
        window.contentView?.addSubview(host)

        // 1. With no text editor focused, ⌘Z undoes and ⇧⌘Z redoes via SheetUndoKeyBridge.Host.
        #expect(host.performKeyEquivalent(with: cmdZ))
        #expect(box.value == 1)
        #expect(host.performKeyEquivalent(with: shiftCmdZ))
        #expect(box.value == 2)

        // 2. With a focused NSTextView that has pending text-field undo, SheetUndoRouter defers cleanly!
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        textView.allowsUndo = true
        window.contentView?.addSubview(textView)
        window.makeFirstResponder(textView)
        textView.insertText("hello", replacementRange: NSRange(location: 0, length: 0))
        if let textUndo = textView.undoManager, !textUndo.canUndo {
            textUndo.registerUndo(withTarget: textView) { $0.string = "" }
        }
        #expect(SheetUndoRouter.shouldDeferToTextField(firstResponder: window.firstResponder, action: .undo))
        #expect(!host.performKeyEquivalent(with: cmdZ))
        #expect(box.value == 2) // Parent sheet undo was NOT hijacked while text field had pending undo!
    }

    // MARK: - 6. Helium Tier Badge Rendering & State

    @Test("ModelTierBadges hosts cleanly for Gemini Helium and non-Helium models")
    func heliumTierBadgeViewHosting() {
        let heliumView = ModelTierBadges(
            modelID: GeminiModelCatalog.heliumModelID,
            local: false,
            showAccessBadge: true,
            showPrivacyPopover: true
        )
        let host = NSHostingView(rootView: heliumView)
        let size = host.fittingSize
        #expect(size.width > 0 && size.height > 0)

        let localView = ModelTierBadges(
            modelID: "mlx-community/Qwen3.8-27B-4bit",
            local: true,
            showAccessBadge: true,
            showPrivacyPopover: false
        )
        let localHost = NSHostingView(rootView: localView)
        let localSize = localHost.fittingSize
        #expect(localSize.width > 0 && localSize.height > 0)
        // Helium badge adds an extra pill so its fitting width is wider than a single-pill Local badge.
        #expect(size.width > localSize.width)
    }
}
