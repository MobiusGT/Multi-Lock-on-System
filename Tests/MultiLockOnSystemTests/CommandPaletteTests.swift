import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("12-17 Command Palette")
struct CommandPaletteTests {
    typealias ID = CommandPaletteCommandID

    @Test("Title, prefix, word, acronym, subsequence and keyword ranking")
    func search() throws {
        let context = CommandPaletteContext(hasActiveJob: true, hasVideoSource: true, hasCues: true)
        let cases: [(String, ID)] = [
            ("UNDO", .undo), ("  smart re ", .smartRewrap), ("rewrap", .smartRewrap),
            ("tqc", .theaterQC), ("pgs", .export), ("srm", .smartRewrap), ("f&r", .findReplace),
            ("fr", .findReplace), ("smtrwp", .smartRewrap), ("benchmark", .engineShootout),
            ("⌥⌘K", .checkpoints), ("second display", .popOutMonitor), ("sac", .splitCue),
        ]
        for (query, expected) in cases {
            let matches = CommandPaletteEngine.search(query: query, context: context)
            #expect(matches.first?.id == expected, "Query \(query)")
            #expect(matches == CommandPaletteEngine.search(query: query, context: context))
        }
        let item = try #require(CommandPaletteEngine.search(query: "PGS", context: context).first)
        let range = try #require(item.matchedTitleRanges.first)
        #expect(item.item.title[range] == "PGS")
        #expect(CommandPaletteEngine.search(query: "nothing-matches-this", context: context).isEmpty)
    }

    @Test("Recents affect ties, available commands lead, unavailable recents stay behind")
    func ranking() {
        var c = CommandPaletteContext(activeWorkspace: .flaggedReview, hasActiveJob: true, hasCues: true)
        #expect(CommandPaletteEngine.search(query: "", context: c).first?.id == .findReplace)
        let recent: [ID] = [.undo, .karaoke, .export]
        let empty = CommandPaletteEngine.search(query: "", context: c, recentIDs: recent)
        #expect(empty.prefix(2).map(\.id) == [.karaoke, .export])
        #expect(CommandPaletteEngine.search(query: "export", context: c, recentIDs: [.exportCSV]).first?.id == .exportCSV)
        c.hasCues = false
        let matches = CommandPaletteEngine.search(query: "export", context: c, recentIDs: [.export])
        #expect(matches.first?.id == .exportArchive)
        #expect(!CommandPaletteEngine.search(query: "", context: c, includeUnavailable: false).contains {
            $0.item.availability != .available
        })
        #expect(CommandPaletteEngine.search(query: "undo", context: c, includeUnavailable: false).isEmpty)
    }

    @Test("Availability follows the current scope, selection, transport and operation state")
    func availability() {
        var c = CommandPaletteContext()
        func state(_ id: ID) -> CommandPaletteAvailability { CommandPaletteEngine.availability(for: id, context: c) }
        #expect(state(.sourcePreFlight) == .unavailable(reason: "Select an episode first"))
        #expect(state(.textLock) == .unavailable(reason: "Select a cue first"))
        #expect(state(.translateUsingTranscript) == .unavailable(reason: "Open a Sub Compare session first"))
        #expect(state(.undo) == .unavailable(reason: "Nothing to undo"))
        for id in [ID.translateCC, .translateForeignSubs, .sampleProject, .restoreArchive, .keyboardShortcuts] {
            #expect(state(id) == .available)
        }
        c.hasActiveJob = true
        #expect(state(.sourcePreFlight) == .unavailable(reason: "Load a video source first"))
        #expect(state(.exportArchive) == .available)
        c.hasVideoSource = true
        #expect(state(.sourcePreFlight) == .available)
        #expect(state(.findReplace) != .available)
        c.hasCues = true
        c.hasSelectedCue = true
        c.activeWorkspace = .flaggedReview
        for id in [ID.textLock, .timingLock, .translatorNote, .splitCue, .contextRail, .coverage, .rawSigns,
                   .theaterQC, .smartRewrap, .checkpoints, .reextractSelection, .engineShootout, .export] {
            #expect(state(id) == .available)
        }
        c.isTheaterQCActive = true
        #expect(state(.theaterQC) != .available)
        c.hasMissingMedia = true
        #expect(state(.relinkMedia) == .available)
        #expect(state(.popOutMonitor) != .available)
        c.isPopOutMonitorOpen = true
        #expect(state(.popOutMonitor) == .available)
        c.activeWorkspace = .subCompare
        c.hasActiveSubCompare = true
        c.canUndo = true
        c.canRedo = true
        c.hasSeasonJobs = true
        c.hasInlinePlayer = true
        for id in [ID.onionSkin, .translateUsingTranscript, .undo, .redo, .seasonAutoMaster] {
            #expect(state(id) == .available)
        }
        c.isBusyExporting = true
        c.isTranslating = true
        for id in [ID.export, .exportArchive, .seasonAutoMaster, .translateUsingTranscript, .engineShootout] {
            #expect(state(id) != .available)
        }
    }

    @Test("All displayed shortcuts come from unique catalog bindings")
    func shortcuts() throws {
        let entries = KeyboardShortcutsCatalog.allEntries
        let globals = entries.filter(\.isGlobal)
        #expect(KeyboardShortcutsCatalog.duplicateGlobalShortcuts().isEmpty)
        #expect(globals.filter { $0.keyComboText == "⌘K" }.map(\.title) == ["Open Command Palette"])
        let combos = (1...9).map { "⌘\($0)" } + ["⌘K", "⌘E", "⌥⌘F", "⌥⌘K", "⌃⌘T", "⌘/", "⌘Z", "⇧⌘Z"]
            + ["⌘N", "⌥⌘O", "⌘S", "⇧⌘S", "⇧⌘I", "⌃⌘[", "⌃⌘]"]
        for combo in combos { #expect(globals.count { $0.keyComboText == combo } == 1) }
        let items = CommandPaletteEngine.items(context: .init())
        #expect(items.map(\.id) == ID.allCases)
        #expect(Set(items.map(\.category)) == Set(CommandPaletteCategory.allCases))
        for item in items {
            let link = [.translateCC, .translateForeignSubs].contains(item.id) ? ID.aiDrafts : item.id
            #expect(item.shortcutDisplay == entries.first { $0.id == link.rawValue }?.keyComboText)
        }
        #expect(Set(items.compactMap(\.shortcutDisplay)) == Set(combos).subtracting(["⌘K"]))
    }

    @Test("Dispatch uses the main undo stack, previews only, and preserves all five stage records and the export fingerprint")
    @MainActor
    func dispatch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        do {
            try await checkDispatch(model, root: root)
        } catch {
            await model.teardownAllPlaybackControllers()
            throw error
        }
        await model.teardownAllPlaybackControllers()
    }

    @MainActor
    private func checkDispatch(_ model: AppModel, root: URL) async throws {
        model.toggleCommandPalette()
        #expect(model.isCommandPalettePresented)
        #expect(!model.executePaletteCommand(.splitCue))
        #expect(model.recentCommandPaletteIDs.isEmpty)
        model.toggleCommandPalette()
        #expect(!model.isCommandPalettePresented)

        let job = ExtractionJob(title: "Palette", sourcePath: root.appending(path: "test.mkv").path)
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 100, endMs: 3200,
                              engineAText: "One line", engineBText: "One line", editedText: "One line")
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        model.selectedJobUID = job.uid
        model.selectedCueUID = cue.uid
        let cache = model.stageCache
        let fp = StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job))
        try cache.saveStage1Cues([], fingerprint: fp.stage1, jobUID: job.uid)
        try cache.saveStage15STT([], fingerprint: fp.stage15, jobUID: job.uid)
        try cache.saveStage2OCR([], fingerprint: fp.stage2, jobUID: job.uid)
        try cache.saveStage25Enrichment([], fingerprint: fp.stage25, jobUID: job.uid)
        try cache.saveStage35QA([], fingerprint: fp.stage35, jobUID: job.uid)
        let manifest = cache.loadManifest(for: job.uid)
        let before = try await model.makeExportContext(jobUID: job.uid).prepare(container: model.container)
        model.toggleCommandPalette()
        model.toggleCommandPalette()
        model.toggleCommandPalette()
        #expect(model.executePaletteCommand(.keyboardShortcuts))
        #expect(!model.isCommandPalettePresented)
        #expect(model.showKeyboardShortcuts)
        model.toggleCommandPalette()
        #expect(!model.isCommandPalettePresented)
        model.toggleKeyboardShortcuts()
        for page in SidebarItem.allCases {
            let id = try #require(ID(rawValue: "view." + page.rawValue))
            #expect(model.executePaletteCommand(id))
            #expect(model.sidebar == page)
        }
        #expect(model.recentCommandPaletteIDs.count == 8)
        #expect(model.executePaletteCommand(.flaggedReview))
        #expect(model.recentCommandPaletteIDs.first == .flaggedReview)
        #expect(Set(model.recentCommandPaletteIDs).count == 8)
        for id in [ID.smartRewrap, .qcFixIt, .sourcePreFlight, .coverage, .renderedQC, .reextractSelection,
                   .engineShootout, .translatorNote, .rawSigns, .splitCue, .export] {
            #expect(model.executePaletteCommand(id))
            #expect(model.workspaceSheet?.id == id)
            model.toggleCommandPalette()
            #expect(!model.isCommandPalettePresented)
            #expect(!model.executePaletteCommand(.export))
            model.workspaceSheet = nil
        }
        #expect(model.executePaletteCommand(.findReplace))
        #expect(model.isFindReplacePresented)
        #expect(!model.executePaletteCommand(.export))
        model.isFindReplacePresented = false
        #expect(model.executePaletteCommand(.contextRail))
        #expect(model.showReviewContextRail)
        var onionSkin = false
        #expect(model.executePaletteCommand(.onionSkin, toggleOnionSkin: { onionSkin.toggle() }))
        #expect(onionSkin)
        model.isPopOutMonitorOpen = true
        var focusedMonitor = false
        #expect(model.executePaletteCommand(.popOutMonitor, openMonitor: { focusedMonitor = true }))
        #expect(focusedMonitor)
        model.isPopOutMonitorOpen = false
        let after = try await model.makeExportContext(jobUID: job.uid).prepare(container: model.container)
        #expect(before.computeMasteringFingerprint().fingerprint == after.computeMasteringFingerprint().fingerprint)
        #expect(cache.loadManifest(for: job.uid) == manifest)
        #expect(StageCacheManager.computeFingerprints(inputs: model.stageCacheInputs(for: job)) == fp)
        #expect(cache.loadStage1Cues(jobUID: job.uid) != nil)
        #expect(cache.loadStage15STT(jobUID: job.uid) != nil)
        #expect(cache.loadStage2OCR(jobUID: job.uid) != nil)
        #expect(cache.loadStage25Enrichment(jobUID: job.uid) != nil)
        #expect(cache.loadStage35QA(jobUID: job.uid) != nil)

        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        #expect(model.executePaletteCommand(.textLock, undoManager: manager))
        manager.endUndoGrouping()
        #expect(cue.cueLocks.contains(.text))
        #expect(model.executePaletteCommand(.undo, undoManager: manager))
        #expect(!cue.cueLocks.contains(.text))
        #expect(model.executePaletteCommand(.redo, undoManager: manager))
        #expect(cue.cueLocks.contains(.text))
        #expect(model.executePaletteCommand(.subCompare))
        #expect(!model.executePaletteCommand(.textLock))
        let row = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "Bienvenue",
                                masterStartMs: 100, masterEndMs: 3200)
        model.subCompareRows = [row]
        model.subCompareSelectedRowID = row.id
        #expect(model.executePaletteCommand(.splitCue))
        if case .split(let request) = model.workspaceSheet {
            #expect(request.subCompareRowID == row.id)
            #expect(request.jobUID == nil)
        } else { Issue.record("Expected a comparison split preview") }
        model.workspaceSheet = nil
        #expect(model.executePaletteCommand(.translateUsingTranscript))
        #expect(model.sidebar == .aiDrafts)
        #expect(model.aiDraftsWorkspaceMode == .translateForeignSubs)
        #expect(model.relayPrimaryCues.count == 1)
        #expect(!model.relayIsTranslating)
        #expect(model.executePaletteCommand(.translateCC))
        #expect(model.aiDraftsWorkspaceMode == .translateCC)
        #expect(!model.relayIsTranslating)
    }
}
