import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("12-19b Season Progress Matrix engine")
struct SeasonProgressMatrixEngineTests {
    // MARK: - Fixtures

    private static let allCached: [PipelineStage: StageCacheState] = [
        .stage1CueDetection: .cached, .stage15AudioSTT: .cached, .stage2VisionOCR: .cached, .stage25Enrichment: .cached,
    ]

    /// A completed, reviewed, QC-clean episode. Tests change one thing at a time.
    private static func readyInput(
        _ title: String = "Ep 01",
        presetID: UUID? = nil,
        presetName: String = "Show A",
        exported: String? = "Ep 01.ass"
    ) -> EpisodeProgressInput {
        EpisodeProgressInput(
            episodeTitle: title,
            presetID: presetID,
            presetName: presetName,
            phase: .completed,
            stageStates: allCached,
            cueCount: 120,
            reviewableCueCount: 118,
            flaggedCueCount: 0,
            approvedTextCount: 118,
            approvedTimingCount: 59,
            chapterCount: 4,
            hasOpeningChapter: true,
            hasEndingChapter: true,
            preExportQCErrors: 0,
            preExportQCWarnings: 0,
            honorificVariantCueCount: 6,
            exportedFilename: exported
        )
    }

    // MARK: - Episodes

    @Test("A fully reviewed, QC-clean, exported episode is 100% and ready")
    func fullyReadyEpisode() {
        let row = SeasonProgressMatrixEngine.evaluate(Self.readyInput())

        #expect(row.completionPercent == 100)
        #expect(row.isReadyToMaster)
        #expect(row.nextAction == .ready)
        #expect(row.cells.map(\.stage) == SeasonProgressStage.allCases)
        #expect(row.cells.allSatisfy { $0.state == .done })
        #expect(row.review.detail.contains("100% text"))
        #expect(row.review.detail.contains("50% timing"))
        #expect(row.export.detail.contains("Dual eng/enm"))
    }

    @Test("Ready to master but not exported asks to export, short of 100%")
    func readyButNotExported() {
        let row = SeasonProgressMatrixEngine.evaluate(Self.readyInput(exported: nil))

        #expect(row.isReadyToMaster)
        #expect(row.nextAction == .exportMaster)
        #expect(row.export.state == .notRun)
        #expect(row.export.detail.hasPrefix("Ready to export."))
        #expect(row.completionPercent == 87)
    }

    @Test("A queued job with nothing extracted asks to extract")
    func unextractedQueuedJob() {
        let row = SeasonProgressMatrixEngine.evaluate(EpisodeProgressInput(episodeTitle: "Ep 03"))

        #expect(row.nextAction == .extract)
        #expect(!row.isReadyToMaster)
        #expect(row.completionPercent == 0)
        #expect(row.bitmap.state == .notRun)
        #expect(row.review.state == .notRun)
        #expect(row.preExportQC.state == .notRun)
        #expect(row.chapters.state == .notApplicable)
        #expect(row.export.state == .notRun)
    }

    @Test("A running stage shows In Progress and keeps Extract as the next action")
    func extractingJob() {
        var input = EpisodeProgressInput(episodeTitle: "Ep 04", phase: .extracting, runningStage: .stage2VisionOCR, cueCount: 40)
        input.stageStates = [.stage1CueDetection: .cached, .stage15AudioSTT: .cached]
        let row = SeasonProgressMatrixEngine.evaluate(input)

        #expect(row.bitmap.state == .done)
        #expect(row.audioSTT.state == .done)
        #expect(row.ocrEnrichment.state == .inProgress)
        #expect(row.nextAction == .extract)
    }

    @Test("Standalone VobSub without companion media skips Stage 1.5")
    func standaloneVobSub() {
        var input = Self.readyInput("VobSub Ep 05", exported: nil)
        input.isBitmapSource = true
        input.isStandaloneBitmap = true
        input.runsAudioSTT = false
        input.runsStage25 = false
        input.stageStates = [.stage1CueDetection: .cached, .stage2VisionOCR: .cached]
        let row = SeasonProgressMatrixEngine.evaluate(input)

        #expect(row.isStandaloneBitmap)
        #expect(row.audioSTT.state == .notApplicable)
        #expect(row.ocrEnrichment.state == .done)
        #expect(row.bitmap.detail.contains("Bitmap decode"))
        #expect(row.isReadyToMaster)
        #expect(row.nextAction == .exportMaster)
    }

    @Test("Flagged cues block mastering and come first")
    func flaggedCues() {
        var input = Self.readyInput()
        input.flaggedCueCount = 3
        input.openTheaterQCNotes = 2
        input.preExportQCErrors = 1
        let row = SeasonProgressMatrixEngine.evaluate(input)

        #expect(row.review.state == .warning("3 flagged"))
        #expect(!row.review.isSatisfied)
        #expect(!row.isReadyToMaster)
        #expect(row.nextAction == .reviewFlagged)
    }

    @Test("Open Theater QC notes come next once review is clear")
    func openTheaterQCNotes() {
        var input = Self.readyInput()
        input.openTheaterQCNotes = 2
        input.resolvedTheaterQCNotes = 5
        input.preExportQCErrors = 4
        let row = SeasonProgressMatrixEngine.evaluate(input)

        #expect(row.theaterQC.state == .warning("2 open"))
        #expect(row.theaterQC.detail == "2 of 7 QC notes unresolved.")
        #expect(row.nextAction == .resolveTheaterQC)
        #expect(!row.isReadyToMaster)
    }

    @Test("Pre-Export QC errors block mastering; warnings stay advisory")
    func preExportQC() {
        var errors = Self.readyInput()
        errors.preExportQCErrors = 2
        errors.preExportQCWarnings = 5
        let blocked = SeasonProgressMatrixEngine.evaluate(errors)
        #expect(blocked.preExportQC.state == .warning("2 errors"))
        #expect(blocked.nextAction == .fixPreExportQC)
        #expect(!blocked.isReadyToMaster)
        #expect(blocked.preExportQCIssueCount == 7)

        var warnings = Self.readyInput()
        warnings.preExportQCWarnings = 1
        let advisory = SeasonProgressMatrixEngine.evaluate(warnings)
        #expect(advisory.preExportQC.state == .warning("1 warning"))
        #expect(advisory.preExportQC.isSatisfied)
        #expect(advisory.isReadyToMaster)
        #expect(advisory.nextAction == .ready)
    }

    @Test("Stale caches and OP/ED hints stay advisory")
    func advisoryCells() {
        var input = Self.readyInput()
        input.stageStates[.stage1CueDetection] = .stale
        input.openingTemplate = .ready
        input.hasOpeningChapter = false
        let row = SeasonProgressMatrixEngine.evaluate(input)

        #expect(row.bitmap.state == .stale)
        #expect(row.chapters.state == .warning("No OP chapter"))
        #expect(row.isReadyToMaster)
        #expect(row.nextAction == .ready)
    }

    @Test("Export candidates follow the export sheet's default names")
    func exportCandidates() {
        let names = SeasonProgressMatrixEngine.exportCandidateFilenames(
            sourcePath: "/Shows/Ep 01.mkv", mediaPath: "/Shows/Ep 01.mkv", title: "Ep 01"
        )
        #expect(names.first == "Ep 01.ass")
        #expect(names.contains("Ep 01.eng.ass"))
        #expect(names.contains("Ep 01.enm.ass"))
        #expect(names.contains("Ep 01.muxed.mkv"))
        #expect(names.contains("Ep 01.en.srt"))
        #expect(Set(names).count == names.count)
    }

    // MARK: - Season

    @Test("Episodes sort naturally, so Ep 2 comes before Ep 10")
    func naturalEpisodeOrder() {
        let summary = SeasonProgressMatrixEngine.evaluate(inputs: [
            Self.readyInput("Ep 10"), Self.readyInput("Ep 2"), Self.readyInput("Ep 1"),
        ])
        #expect(summary.rows.map(\.episodeTitle) == ["Ep 1", "Ep 2", "Ep 10"])
    }

    @Test("The season rollup totals every episode and recomputes for one Show Preset")
    func seasonRollup() {
        let showA = UUID()
        let showB = UUID()
        var flagged = Self.readyInput("Ep 2", presetID: showA)
        flagged.flaggedCueCount = 4
        var notes = Self.readyInput("Ep 3", presetID: showA)
        notes.openTheaterQCNotes = 2
        var qc = Self.readyInput("Movie", presetID: showB, presetName: "Show B")
        qc.preExportQCErrors = 1
        qc.preExportQCWarnings = 2

        let summary = SeasonProgressMatrixEngine.evaluate(inputs: [
            Self.readyInput("Ep 1", presetID: showA), flagged, notes, qc,
        ])
        #expect(summary.totalEpisodes == 4)
        #expect(summary.readyToMasterCount == 1)
        #expect(summary.totalFlaggedCues == 4)
        #expect(summary.totalOpenTheaterQCNotes == 2)
        #expect(summary.totalPreExportQCIssues == 3)
        #expect(summary.totalPreExportQCErrors == 1)
        #expect(summary.presets.map(\.name) == ["Show A", "Show B"])
        #expect(summary.presets.map(\.episodeCount) == [3, 1])

        let showAOnly = summary.filtered(presetID: showA)
        #expect(showAOnly.totalEpisodes == 3)
        #expect(showAOnly.totalPreExportQCIssues == 0)
        #expect(showAOnly.rows.map(\.episodeTitle) == ["Ep 1", "Ep 2", "Ep 3"])
        #expect(summary.filtered(presetID: nil) == summary)
        #expect(SeasonProgressSummary.empty.totalEpisodes == 0)
    }
}

@Suite("12-19b Verified Keyboard Shortcuts catalog")
struct KeyboardShortcutsCatalogTests {
    private static let entries = KeyboardShortcutsCatalog.allEntries

    private static func ids(_ entries: [ShortcutEntry]) -> [String] { entries.map(\.id) }

    @Test("The catalog is non-empty with unique IDs and complete entries")
    func catalogIsComplete() {
        #expect(!Self.entries.isEmpty)
        #expect(Set(Self.ids(Self.entries)).count == Self.entries.count)
        for entry in Self.entries {
            #expect(!entry.title.isEmpty, "\(entry.id)")
            #expect(!entry.detail.isEmpty, "\(entry.id)")
            #expect(!entry.keyCaps.isEmpty, "\(entry.id)")
            #expect(!entry.scopes.isEmpty, "\(entry.id)")
        }
    }

    @Test("Modifiers come first, in Apple order (⌃ ⌥ ⇧ ⌘)")
    func modifierOrder() {
        let order = ["⌃", "⌥", "⇧", "⌘"]
        for entry in Self.entries {
            let modifiers = entry.keyCaps.prefix { order.contains($0) }
            #expect(Array(modifiers) == order.filter(modifiers.contains), "\(entry.id)")
            #expect(!entry.keyCaps.dropFirst(modifiers.count).contains(where: order.contains), "\(entry.id)")
        }
    }

    @Test("No two actions share a key where both work", arguments: ShortcutScope.allCases)
    func noCollisions(scope: ShortcutScope) {
        let active = Self.entries.filter { $0.isGlobal || $0.scopes.contains(scope) }
        let shared = Dictionary(grouping: active) { $0.keyComboText.uppercased() }.filter { $1.count > 1 }
        #expect(shared.isEmpty, "\(shared.mapValues { $0.map(\.id) })")
        #expect(KeyboardShortcutsCatalog.duplicateGlobalShortcuts().isEmpty)
    }

    @Test("Theater QC moves 5 seconds with the arrows and one frame with comma and period")
    func theaterTransportKeys() {
        func theater(_ query: String) -> [String] {
            Self.ids(KeyboardShortcutsCatalog.filtered(query: query, activeScope: .theaterQC, category: .theaterQC))
        }
        #expect(Self.entries.first { $0.id == "theater.back" }?.keyCaps == ["←"])
        #expect(Self.entries.first { $0.id == "theater.forward" }?.keyCaps == ["→"])
        #expect(theater("comma").first == "theater.previous-frame")
        #expect(theater("period").first == "theater.next-frame")
        #expect(theater("left").contains("theater.back"))
        #expect(Self.entries.first { $0.id == "theater.next-frame" }?.spokenKeyCombo == "Period")
    }

    @Test("⌘K stays assigned to the Command Palette")
    func commandKOpensPalette() {
        #expect(Self.entries.filter { $0.keyCaps == ["⌘", "K"] }.map(\.id) == ["view.command-palette"])
        #expect(Self.entries.first { $0.keyCaps == ["⌥", "⌘", "K"] }?.id == "file.checkpoints")
    }

    @Test(
        "App.swift menu, sidebar, inspector, Settings and Undo bindings are listed verbatim",
        arguments: [
            ["⌘", "1"], ["⌘", "9"], ["⌘", "+"], ["⌘", ","], ["⌃", "⌘", "S"], ["⌃", "⌘", "I"], ["⌘", "O"],
            ["⇧", "⌘", "O"], ["⌘", "R"], ["⇧", "⌘", "R"], ["⌘", "."], ["⌘", "E"], ["⌥", "⌘", "F"], ["⌥", "⌘", "K"],
            ["⌃", "⌘", "T"], ["⌘", "I"], ["⇧", "⌘", "T"], ["⇧", "⌘", "D"], ["⌥", "⌘", "S"], ["⌥", "⌘", "M"],
            ["⌥", "Space"], ["⇧", "⌘", "N"], ["⌘", "⌫"], ["⇧", "⌘", "P"], ["⌥", "⌘", "↓"], ["⌥", "⌘", "↑"],
            ["⌘", "Z"], ["⇧", "⌘", "Z"], ["⌘", "/"],
        ]
    )
    func menuBindingsArePresent(keyCaps: [String]) {
        #expect(Self.entries.contains { $0.keyCaps == keyCaps })
    }

    @Test("Sub Compare shows its own keys and global ones, never another workspace's")
    func subCompareScope() {
        let results = KeyboardShortcutsCatalog.filtered(query: "", activeScope: .subCompare, category: nil)
        let ids = Self.ids(results)
        #expect(ids.contains("subcompare.play-section"))
        #expect(ids.contains("subcompare.pick-track-option"))
        #expect(ids.contains("timeline.bypass-snap"))
        #expect(ids.contains("file.export"))
        #expect(!ids.contains("theater.log-note"))
        #expect(!ids.contains("karaoke.export"))
        #expect(!ids.contains("flagged.next-arrow"))
        #expect(results.allSatisfy { $0.isGlobal || $0.scopes.contains(.subCompare) })
        // Workspace entries come before global ones.
        let firstGlobal = results.firstIndex(where: \.isGlobal) ?? results.endIndex
        #expect(results[..<firstGlobal].allSatisfy { $0.scopes.contains(.subCompare) })
        #expect(results[firstGlobal...].allSatisfy { $0.isGlobal })
    }

    @Test("Theater QC and Flagged Review scopes keep their own keys")
    func theaterAndFlaggedScopes() {
        let theater = Self.ids(KeyboardShortcutsCatalog.filtered(query: "", activeScope: .theaterQC, category: .theaterQC))
        #expect(theater.first == "theater.play")
        #expect(theater.contains("theater.log-note"))
        #expect(theater.contains("theater.open"))

        let flagged = Self.ids(KeyboardShortcutsCatalog.filtered(query: "", activeScope: .flaggedReview, category: nil))
        #expect(flagged.contains("flagged.next-arrow"))
        #expect(flagged.contains("review.verify-next"))
        #expect(!flagged.contains("subcompare.next-conflict"))
        #expect(!flagged.contains("timingfixer.ab"))
    }

    @Test("All Shortcuts keeps every entry, with the active workspace first")
    func allShortcuts() {
        let results = KeyboardShortcutsCatalog.filtered(
            query: "", activeScope: .timingFixer, category: nil, includeOtherScopes: true
        )
        #expect(results.count == Self.entries.count)
        #expect(results.first?.scopes.contains(.timingFixer) == true)
        #expect(KeyboardShortcutsCatalog.filtered(query: "", activeScope: nil, category: nil) == Self.entries)
    }

    @Test("Search matches action titles, key symbols and modifier words")
    func search() {
        let all = { (query: String) in
            Self.ids(KeyboardShortcutsCatalog.filtered(query: query, activeScope: nil, category: nil))
        }
        #expect(all("checkpoints") == ["file.checkpoints"])
        #expect(all("⌥⌘K") == ["file.checkpoints"])
        #expect(all("⌘⌥k") == ["file.checkpoints"])
        let spoken = all("option command k")
        #expect(spoken.contains("file.checkpoints"))
        #expect(!spoken.contains("view.capture-queue"))
        #expect(all("THEATER QC MODE").contains("theater.open"))

        let option = KeyboardShortcutsCatalog.filtered(query: "option", activeScope: nil, category: nil)
        #expect(option.contains { $0.id == "timeline.bypass-snap" })
        #expect(option.allSatisfy { $0.keyCaps.contains("⌥") || "\($0.title) \($0.detail)".localizedCaseInsensitiveContains("option") })

        let shift = all("shift")
        #expect(shift.contains("subcompare.play-section"))
        #expect(shift.contains("timeline.chained-trim"))
        #expect(all("escape").contains("theater.escape"))
        #expect(all("space").contains("review.preview"))
        #expect(all("xylophone").isEmpty)
    }
}
