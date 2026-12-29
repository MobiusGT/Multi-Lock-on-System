import AppKit
import Foundation
import MultiLockOnSystemKit
import SQLite3
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

// 22h (S-200): the schema got a version, the transient state left `Models.swift`, and the Export sheet got a session.
// Nothing of it may show, so every test here compares with what was there before.

@MainActor
@Suite("22h · Versioned schema", .serialized)
struct Milestone22hAppTests {
    /// What 1.3.0 did until now: the three models without a version and without a plan.
    private func openUnversioned(_ url: URL) throws -> ModelContainer {
        try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(url: url))
    }

    /// Every row of the three tables, column by column, and the names of all tables.
    private func contents(of url: URL) throws -> (tables: Set<String>, rows: [String: [String]]) {
        var db: OpaquePointer?
        // A container that was just released may still be closing the file. This waits for it, and a file that is only opened
        // for reading could not bring back the shared memory of the log that the last one to close removes.
        try #require(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5_000)
        func query(_ sql: String) throws -> [String] {
            var statement: OpaquePointer?
            try #require(sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, "\(sql): \(String(cString: sqlite3_errmsg(db)))")
            defer { sqlite3_finalize(statement) }
            var rows: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                rows.append((0..<sqlite3_column_count(statement)).map { column in
                    let name = String(cString: sqlite3_column_name(statement, column))
                    guard let bytes = sqlite3_column_blob(statement, column) else { return "\(name)=" }
                    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
                    return "\(name)=\(data.base64EncodedString())"
                }.joined(separator: "|"))
            }
            return rows
        }
        let tables = try query("SELECT name FROM sqlite_master WHERE type = 'table'").map {
            String(decoding: Data(base64Encoded: String($0.dropFirst("name=".count))) ?? Data(), as: UTF8.self)
        }
        var rows: [String: [String]] = [:]
        for table in ["ZEXTRACTIONJOB", "ZSUBTITLECUE", "ZSHOWPRESET"] { rows[table] = try query("SELECT * FROM \(table) ORDER BY Z_PK") }
        return (Set(tables), rows)
    }

    @Test("The plan has one version, with the same entities as the store had without one")
    func schema() {
        #expect(MLSSchemaV1.versionIdentifier == Schema.Version(1, 3, 0))
        #expect(MLSMigrationPlan.schemas.count == 1 && MLSMigrationPlan.stages.isEmpty)
        let versioned = Schema(versionedSchema: MLSSchemaV1.self)
        #expect(Set(versioned.entities.map(\.name)) == ["ExtractionJob", "SubtitleCue", "ShowPreset"])
        #expect(Set(versioned.entities) == Set(Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self]).entities))
    }

    @Test("A 1.3.0 store without a version opens twice with every row as it was, and still opens without the plan")
    func unversionedStore() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-22h-store-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "v130.store")
        let ids = (0..<4).map { _ in UUID() }
        try autoreleasepool {
            let container = try openUnversioned(url)
            for (i, id) in ids.enumerated() {
                let preset = ShowPreset(name: "Show \(i)")
                preset.cleanCopy = i == 1
                preset.customHonorifics = [CustomHonorificRule(suffix: "senpai", action: .keep, notes: "Rule \(i)")]
                let job = ExtractionJob(title: "Episode \(i) — 光", sourcePath: "/tmp/episode-\(i).mkv", status: .completed)
                job.uid = id
                job.presetUID = preset.uid
                job.cueCount = 3
                job.trackCueInclusionOverrides = [.init(cueID: id, trackKind: .englishFullDialogue, included: false)]
                container.mainContext.insert(preset)
                container.mainContext.insert(job)
                for n in 1...3 {
                    let cue = SubtitleCue(jobUID: id, index: n, startMs: n * 1_000, endMs: n * 1_000 + 800,
                                          engineAText: "raw \(n)", engineBText: "", editedText: "Line \(i).\(n)")
                    cue.sttOriginal = "光 \(n)"
                    cue.cueLocks = [.text]
                    cue.isKaraoke = n == 2
                    container.mainContext.insert(cue)
                }
            }
            try container.mainContext.save()
        }
        let before = try contents(of: url)
        #expect(before.rows.mapValues(\.count) == ["ZEXTRACTIONJOB": 4, "ZSUBTITLECUE": 12, "ZSHOWPRESET": 4])

        for _ in 0..<2 {
            try autoreleasepool {
                let container = Store.makeContainer(at: url, backupsDirectory: root.appending(path: "backups"))
                #expect(Store.lastRecoveryOutcome == nil)
                #expect(container.schema.version == Schema.Version(1, 3, 0) && container.migrationPlan != nil)
                let context = container.mainContext
                let jobs = try context.fetch(FetchDescriptor<ExtractionJob>()), presets = try context.fetch(FetchDescriptor<ShowPreset>())
                #expect(Set(jobs.map(\.uid)) == Set(ids) && presets.count == 4)
                for (i, id) in ids.enumerated() {
                    let job = try #require(jobs.first { $0.uid == id }), preset = try #require(presets.first { $0.uid == job.presetUID })
                    #expect(job.title == "Episode \(i) — 光" && job.status == .completed)
                    #expect(job.trackCueInclusionOverrides.map(\.cueID) == [id])
                    #expect(preset.name == "Show \(i)" && preset.cleanCopy == (i == 1) && preset.customHonorifics.map(\.notes) == ["Rule \(i)"])
                    let cues = try context.fetch(FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == id }, sortBy: [SortDescriptor(\.index)]))
                    #expect(cues.map(\.editedText) == (1...3).map { "Line \(i).\($0)" } && cues.map(\.isKaraoke) == [false, true, false])
                    #expect(cues.allSatisfy { $0.cueLocks == [.text] })
                }
            }
            let after = try contents(of: url)
            #expect(after.tables == before.tables && after.rows == before.rows)
        }
        // Someone goes back to the build before this one.
        let old = try openUnversioned(url)
        #expect(try old.mainContext.fetchCount(FetchDescriptor<SubtitleCue>()) == 12)
    }
}

// MARK: - Transient controllers

@MainActor
private func makeModel(_ root: URL? = nil) throws -> AppModel {
    let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
}

/// A task that ends only when someone cancels it.
@MainActor
private func endless() -> Task<Void, Never> {
    Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) } }
}

@MainActor
@Suite("22h · Transient controllers", .serialized)
struct Milestone22hControllerTests {
    /// How often a view that reads `read` would be drawn again for `change`.
    private func redraws(_ read: () -> Void, after change: () -> Void) -> Int {
        final class Count: @unchecked Sendable { var value = 0 }
        let count = Count()
        withObservationTracking(read) { count.value += 1 }
        change()
        return count.value
    }

    @Test("The old names on the model read and write the controllers")
    func forwarding() throws {
        let model = try makeModel()
        let show = UUID(), notice = NoiseNotice?.none
        model.showKeyboardShortcuts = true
        model.isCommandPalettePresented = true
        model.recentCommandPaletteIDs = Array(CommandPaletteCommandID.allCases.prefix(2))
        model.ignoredNoiseCounts[show] = 3
        model.popOutMonitorMode = .theaterQC
        model.noiseNotice = notice
        #expect(model.presentation.showKeyboardShortcuts && model.presentation.isCommandPalettePresented)
        #expect(model.presentation.recentCommandPaletteIDs == Array(CommandPaletteCommandID.allCases.prefix(2)))
        #expect(model.presentation.ignoredNoiseCounts == [show: 3] && model.presentation.popOutMonitorMode == .theaterQC)

        model.presentation.showReviewContextRail = true
        model.presentation.workspaceSheet = nil
        #expect(model.showReviewContextRail && model.workspaceSheet == nil)

        model.seasonSearchQuery = "promise"
        model.seasonProgressPresetFilter = show
        model.seasonMemoryRevision &+= 2
        #expect(model.seasonTools.seasonSearchQuery == "promise" && model.seasonTools.seasonProgressPresetFilter == show)
        #expect(model.seasonTools.seasonMemoryRevision == 2)
        model.seasonTools.showSeasonConsistency = true
        model.seasonTools.isComputingSeasonProgress = true
        #expect(model.showSeasonConsistency && model.isComputingSeasonProgress)

        model.theaterQCRuntime.theaterQCViewingRevision = 7
        #expect(model.theaterQCViewingRevision == 7 && model.theaterQC == nil)
    }

    @Test("A pipeline issue opens its alert, and no issue closes it")
    func pipelineIssue() throws {
        let model = try makeModel()
        model.pipelineIssue = EngineCheck(.packageNotInstalled, "Install ffmpeg.")
        #expect(model.showingPipelineIssue && model.presentation.showingPipelineIssue)
        model.pipelineIssue = nil
        #expect(!model.showingPipelineIssue)
    }

    @Test("A view is drawn again only for the property that it reads, through the old name too")
    func observation() throws {
        let model = try makeModel()
        #expect(redraws { _ = model.showKeyboardShortcuts } after: {
            model.isCommandPalettePresented = true
            model.showReviewContextRail = true
            model.seasonSearchQuery = "a"
            model.theaterQCRuntime.theaterQCViewingRevision &+= 1
            model.searchText = "b"
        } == 0)
        #expect(redraws { _ = model.showKeyboardShortcuts } after: { model.showKeyboardShortcuts = true } == 1)
        #expect(redraws { _ = model.seasonSearchResults } after: { model.seasonSearchQuery = "c" } == 0)
        #expect(redraws { _ = model.seasonSearchQuery } after: { model.seasonTools.seasonSearchQuery = "d" } == 1)
        #expect(redraws { _ = model.theaterQC } after: { model.theaterQCRuntime.theaterQCViewingRevision &+= 1 } == 0)
        #expect(redraws { _ = model.theaterQCViewingRevision } after: { model.theaterQCRuntime.theaterQCViewingRevision &+= 1 } == 1)
        // Handles are no state of a view.
        #expect(redraws { _ = model.theaterQCTeardownTask } after: { model.theaterQCRuntime.theaterQCTeardownTask = Task {} } == 0)
    }

    @Test("The menu follows the open Theater QC, whoever sets it")
    func theaterMenu() throws {
        let model = try makeModel()
        var changes = 0
        let menu = try #require(model.theaterQCRuntime.sessionDidChange)
        model.theaterQCRuntime.sessionDidChange = { changes += 1; menu() }
        model.theaterQC = nil
        model.theaterQCRuntime.theaterQC = nil
        #expect(changes == 2)
    }

    @Test("Cancelling ends the runs of a tool, starts a new generation, and leaves the other tools alone")
    func seasonCancel() throws {
        let model = try makeModel(), tools = model.seasonTools
        let runs = [endless(), endless(), endless()]
        (tools.seasonConsistencyTask, tools.seasonIntelligenceTask, tools.seasonProgressTask) = (runs[0], runs[1], runs[2])
        (tools.isAuditingSeason, tools.isComputingSeasonIntelligence, tools.isComputingSeasonProgress) = (true, true, true)
        model.cancelSeasonConsistencyAudit()
        #expect(runs.map(\.isCancelled) == [true, true, false])
        #expect(!model.isAuditingSeason && !model.isComputingSeasonIntelligence && model.isComputingSeasonProgress)
        #expect([tools.seasonConsistencyGeneration, tools.seasonIntelligenceGeneration, tools.seasonProgressGeneration] == [1, 1, 0])
        model.cancelSeasonProgress()
        #expect(runs[2].isCancelled && model.seasonProgressTask == nil && !model.isComputingSeasonProgress && tools.seasonProgressGeneration == 1)
    }

    @Test("Closing Theater QC keeps its frame grabs, the end of the app does not, and nothing cancels a teardown")
    func theaterCancel() async {
        let runtime = TheaterQCRuntimeController()
        let session = (0..<7).map { _ in endless() }, grab = endless(), teardown = endless()
        runtime.theaterQCOpenTask = session[0]
        runtime.theaterQCSlotTask = session[1]
        runtime.theaterQCNotesTask = session[2]
        runtime.theaterQCPillTask = session[3]
        runtime.theaterQCSubtitleTask = session[4]
        runtime.theaterQCProgressTask = session[5]
        runtime.theaterQCBaselineTask = session[6]
        runtime.theaterQCFrameTasks = [UUID(): grab]
        runtime.theaterQCTeardownTask = teardown
        runtime.cancelSessionTasks()
        #expect(session.allSatisfy(\.isCancelled) && !grab.isCancelled && !teardown.isCancelled)
        runtime.cancelTasks()
        #expect(grab.isCancelled && runtime.theaterQCFrameTasks.isEmpty && !teardown.isCancelled)
        teardown.cancel()
    }

    @Test("The model goes with its controllers and takes their runs along")
    func modelEnds() async throws {
        let audit = endless(), slot = endless(), grab = endless()
        weak var gone: AppModel?
        weak var runtime: TheaterQCRuntimeController?
        try autoreleasepool {
            let model = try makeModel()
            gone = model
            runtime = model.theaterQCRuntime
            model.seasonTools.seasonConsistencyTask = audit
            model.theaterQCRuntime.theaterQCSlotTask = slot
            model.theaterQCRuntime.theaterQCFrameTasks[UUID()] = grab
        }
        for _ in 0..<200 where gone != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(gone == nil && runtime == nil)
        #expect(audit.isCancelled && slot.isCancelled && grab.isCancelled)
    }

    @Test("Every player of the app is still in the registry, once, and the teardown ends the pop-out monitor")
    func players() async throws {
        let model = try makeModel()
        #expect(model.playbackControllers.count == 12 && Set(model.playbackControllers.map(ObjectIdentifier.init)).count == 12)
        model.isPopOutMonitorOpen = true
        await model.teardownAllPlaybackControllers()
        #expect(!model.isPopOutMonitorOpen && model.popOutMonitorMode == nil && model.popOutTeardownTask != nil)
    }
}

// MARK: - Export session

@MainActor
@Suite("22h · Export session", .serialized)
struct Milestone22hExportSessionTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "mls-22h-export-\(UUID())", directoryHint: .isDirectory)

    private func episode(_ lines: [String], preset: ShowPreset? = nil) throws -> (AppModel, ExtractionJob, [SubtitleCue]) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = try makeModel(root.appending(path: "assets"))
        let source = root.appending(path: "Episode 1.mkv")
        try Data([0]).write(to: source)
        let job = ExtractionJob(title: "Episode 1", sourcePath: source.path, status: .completed)
        if let preset {
            model.container.mainContext.insert(preset)
            job.presetUID = preset.uid
        }
        job.cueCount = lines.count
        job.durationSeconds = 120
        model.container.mainContext.insert(job)
        let cues = lines.enumerated().map { place, text in
            SubtitleCue(jobUID: job.uid, index: place + 1, startMs: 1_000 + place * 3_000, endMs: 3_000 + place * 3_000,
                        engineAText: text, engineBText: "", editedText: text)
        }
        cues.forEach(model.container.mainContext.insert)
        try model.container.mainContext.save()
        model.selectedJobUID = job.uid
        return (model, job, cues)
    }

    private func comparison(_ id: UUID = UUID(), offsetMs: Int = 0, notes: Bool = false) -> ExportContext {
        var style = ASSStyleOptions.default
        style.globalTimingOffsetMs = offsetMs
        var context = ExportContext(
            id: id, isComparison: true, sourcePath: "", mediaPath: "", trackPath: "/tmp/master.ass", revisions: [], chapters: [],
            hasOrderedChapters: false, durationMs: 60_000, honorificsPolicy: HonorificsPolicy.flagMismatches.rawValue, glossary: [],
            presetUID: nil, glossaryEntries: [], sceneBoundaries: [], sceneCutsCacheDirectory: nil, opening: nil, ending: nil,
            options: SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Master", presetName: "Show", sourceLanguage: "jpn", assStyle: style),
            table: ExportCueTable(rows: [], cues: [])
        )
        context.includeTheaterQCNotes = notes
        context.theaterQCNoteCount = notes ? 1 : 0
        return context
    }

    private func chapters(_ titles: String...) -> [ChapterDraft] {
        titles.enumerated().map { ChapterDraft(title: $1, startMs: $0 * 40_000, endMs: ($0 + 1) * 40_000) }
    }

    @Test("A new session starts with the choices that the sheet always started with")
    func defaults() {
        let session = ExportSession()
        #expect(session.format == .ass && session.includeSRT && session.includeASS)
        #expect(!session.includeVTT && !session.includePGSSUP && !session.includeReleaseNotes && !session.cleanCopy)
        #expect(session.injectOPEDTemplates && session.includeKaraoke && session.cleanup == SubtitleCleanupOptions() && session.styleDraft == .default)
        #expect((session.pgsResolution, session.pgsFrameRate, session.pgsAnimationMode) == (.hd1080, .fps23_976, .auto))
        #expect(!session.alsoMuxMKV && !session.showMuxSection && !session.muxesMKV && session.muxFontPaths.isEmpty)
        #expect(session.muxTrackTitle == "English (Multi Lock-on)" && session.muxLanguageCode == "eng" && session.muxIsDefault && !session.muxIsForced)
        #expect(session.verifyMuxedMaster && !session.includeAudioQCInVerification)
        #expect(!session.masterCollectFonts && session.masterExcludeSystemFonts && !session.masterHygiene && !session.masterSnapFrames)
        #expect(session.selectedOutputTracks == [.englishFullDialogue] && !session.usesCustomOutputTracks && !session.dualHonorifics)
        #expect(session.chapterDrafts.isEmpty && !session.includeChaptersInMux && !session.orderedChaptersUnlocked && !session.showChapterThumbnails)
        #expect(session.context == nil && session.loadedRevision == nil && session.lastResult == nil && !session.isExporting && !session.isMuxing)
        #expect(session.preExportGate == PreExportQCGate() && session.filenameStem == "subtitles" && session.liveExportPlan == nil)
        #expect([session.exportsASS, session.exportsSRT, session.exportsVTT, session.exportsSUP] == [true, false, false, false])
    }

    @Test("Another episode starts over, and a new change of the same one keeps what was chosen")
    func receive() {
        let session = ExportSession(), id = UUID()
        #expect(session.receive(comparison(id, offsetMs: 120, notes: true), revision: 4, preset: nil))
        #expect(session.loadedRevision == 4 && session.includeReleaseNotes && session.styleDraft.globalTimingOffsetMs == 120)
        #expect(!session.chapterDrafts.isEmpty, "The baseline is proposed at once")

        session.setCleanCopy(true) {}
        session.dualHonorifics = true
        session.selectedOutputTracks = [.englishFullDialogue, .englishHonorifics]
        session.muxFontPaths = ["/tmp/a.ttf"]
        session.styleDraft.globalTimingOffsetMs = -50
        session.includeReleaseNotes = false
        session.includeChaptersInMux = true
        session.chapterDrafts = chapters("Mine")
        session.chapterAIErrorMessage = "Failed"
        session.errorMessage = "Kept"
        #expect(!session.receive(comparison(id, offsetMs: 120, notes: true), revision: 5, preset: nil))
        #expect(session.loadedRevision == 5 && session.cleanCopy && session.dualHonorifics && session.muxFontPaths == ["/tmp/a.ttf"])
        #expect(session.styleDraft.globalTimingOffsetMs == -50 && !session.includeReleaseNotes && session.includeChaptersInMux)
        #expect(session.chapterDrafts.map(\.title) == ["Mine"] && session.errorMessage == "Kept")

        let chapterRun = endless()
        session.chapterAITask = chapterRun
        #expect(session.receive(comparison(), revision: 6, preset: nil))
        #expect(!session.cleanCopy && !session.dualHonorifics && session.muxFontPaths.isEmpty && session.selectedOutputTracks == [.englishFullDialogue])
        #expect(session.styleDraft.globalTimingOffsetMs == 0 && !session.includeReleaseNotes && !session.includeChaptersInMux)
        #expect(session.chapterDrafts.map(\.title) != ["Mine"] && session.chapterAIErrorMessage == nil)
        #expect(chapterRun.isCancelled && session.chapterAITask == nil)
    }

    @Test("The session follows the changes of the app, and says when there is nothing to export")
    func load() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, cues) = try episode(["Hello.", "Second line."])
        let session = ExportSession()
        #expect(await session.load(from: model))
        #expect(session.context?.id == job.uid && session.loadedRevision == model.exportRevision)
        #expect(session.context?.muxSource?.lastPathComponent == "Episode 1.mkv" && session.destinationURL.lastPathComponent == root.lastPathComponent)
        cues[0].editedText = "Changed."
        try model.container.mainContext.save()
        #expect(session.loadedRevision != model.exportRevision && !session.canExport(in: model))
        #expect(await session.load(from: model))
        #expect(session.context?.table.cues.first?.text == "Changed." && session.loadedRevision == model.exportRevision)

        for cue in cues { model.container.mainContext.delete(cue) }
        model.container.mainContext.delete(job)
        try model.container.mainContext.save()
        model.selectedJobUID = nil
        #expect(await !session.load(from: model))
        #expect(session.context == nil && session.errorMessage == nil && session.loadedRevision == model.exportRevision)
    }

    @Test("MKV turns muxing on with a file to put in, and fonts turn MKV on")
    func formats() {
        let session = ExportSession()
        (session.includeSRT, session.includeASS) = (false, false)
        session.format = .mkv
        session.formatDidChange(to: .mkv)
        #expect(session.alsoMuxMKV && session.showMuxSection && session.muxesMKV && session.includeASS)
        session.format = .combined
        session.formatDidChange(to: .combined)
        #expect(!session.alsoMuxMKV && !session.showMuxSection && !session.muxesMKV)
        for (format, writes) in [(SubtitleExportFormat.srt, [false, true, false, false]), (.vtt, [false, false, true, false]), (.pgsSUP, [false, false, false, true])] {
            session.format = format
            #expect([session.exportsASS, session.exportsSRT, session.exportsVTT, session.exportsSUP] == writes)
            #expect(session.usesASSRendering == (format == .pgsSUP) && session.analyzesHonorifics == (format != .srt))
        }
        session.includeSRT = true
        session.attachFonts(["/tmp/a.ttf"])
        #expect(session.format == .mkv && session.includeASS && !session.includeSRT && session.alsoMuxMKV && session.muxFontPaths == ["/tmp/a.ttf"])
    }

    @Test("Clean Copy belongs to the Show Preset, or to the session without one, and a failed save is said")
    func cleanCopy() {
        struct Full: LocalizedError { var errorDescription: String? { "The disk is full." } }
        let session = ExportSession(), preset = ShowPreset(name: "Show")
        var saves = 0
        session.setCleanCopy(true) { saves += 1 }
        #expect(session.cleanCopy && saves == 0)
        session.receive(comparison(), revision: 1, preset: preset)
        #expect(!session.cleanCopy)
        session.setCleanCopy(true) { saves += 1 }
        #expect(session.cleanCopy && preset.cleanCopy && saves == 1 && session.errorMessage == nil)
        session.setCleanCopy(false) { throw Full() }
        #expect(session.errorMessage == "Couldn’t save Clean Copy for this Show Preset. The disk is full.")
    }

    @Test("Dual Honorifics and the enm track are one choice in two places")
    func honorifics() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, _, _) = try episode(["Hi, Ken-san!", "Good morning."])
        let session = ExportSession()
        session.outputTracksDidChange(to: [.englishHonorifics])
        #expect(!session.dualHonorifics, "Nothing is known about the lines yet")

        _ = await session.load(from: model)
        await session.analyzeHonorifics()
        #expect(session.honorificAnalysis?.hasHonorificVariants == true && !session.exportsDualHonorifics)
        session.dualHonorifics = true
        session.dualHonorificsDidChange(to: true)
        #expect(session.selectedOutputTracks == [.englishFullDialogue, .englishHonorifics])
        #expect(session.exportsDualHonorifics && session.usesCustomOutputTracks)
        session.dualHonorifics = false
        session.dualHonorificsDidChange(to: false)
        #expect(session.selectedOutputTracks == [.englishFullDialogue] && !session.usesCustomOutputTracks)
        session.selectedOutputTracks = [.englishHonorifics]
        session.outputTracksDidChange(to: session.selectedOutputTracks)
        #expect(session.dualHonorifics)
        session.dualHonorificsDidChange(to: false)
        #expect(session.selectedOutputTracks == [.englishHonorifics], "One track always stays")
    }

    @Test("A change of the Track Builder is saved with the episode and is one ⌘Z step, also after the sheet is gone")
    func trackOverrides() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, job, cues) = try episode(["Hello.", "Second line."])
        let undo = UndoManager()
        undo.groupsByEvent = false
        weak var gone: ExportSession?
        let choice = [TrackCueInclusionOverride(cueID: cues[0].uid, trackKind: .englishFullDialogue, included: false)]
        do {
            let session = ExportSession()
            gone = session
            _ = await session.load(from: model)
            undo.beginUndoGrouping()
            session.setTrackOverrides(choice, actionName: "Exclude Line", in: model, undoManager: undo)
            undo.endUndoGrouping()
            #expect(session.trackCueOverrides == choice && session.usesCustomOutputTracks && undo.undoActionName == "Exclude Line")
            session.setTrackOverrides(choice, actionName: "Exclude Line", in: model, undoManager: nil)
            session.cancelAllTasks()
        }
        #expect(job.trackCueInclusionOverrides == choice)
        undo.undo()
        #expect(job.trackCueInclusionOverrides.isEmpty && gone?.trackCueOverrides == [] && undo.canRedo)
        undo.redo()
        #expect(job.trackCueInclusionOverrides == choice)
        undo.removeAllActions()
        for _ in 0..<200 where gone != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(gone == nil, "Only the undo steps kept the session")
    }

    @Test("Chapters are replaced in one ⌘Z step, added at the end, and no chapter means nothing to mux")
    func chapterEdits() throws {
        let model = try makeModel(), session = ExportSession(), undo = UndoManager()
        undo.groupsByEvent = false
        session.chapterDrafts = chapters("One", "Two")
        undo.beginUndoGrouping()
        session.replaceChapters(with: chapters("New"), actionName: "Import Chapters", in: model, undoManager: undo)
        undo.endUndoGrouping()
        #expect(session.chapterDrafts.map(\.title) == ["New"] && undo.undoActionName == "Import Chapters")
        undo.undo()
        #expect(session.chapterDrafts.map(\.title) == ["One", "Two"])
        undo.redo()
        #expect(session.chapterDrafts.map(\.title) == ["New"])

        session.appendChapter()
        #expect(session.chapterDrafts.count == 2)
        #expect(session.chapterDrafts[0].endMs == session.chapterDrafts[1].startMs, "The last one gives half of its time")
        session.includeChaptersInMux = true
        session.deleteChapter(id: session.chapterDrafts[1].id, in: model)
        #expect(session.includeChaptersInMux)
        session.deleteChapter(id: session.chapterDrafts[0].id, in: model)
        #expect(session.chapterDrafts.isEmpty && !session.includeChaptersInMux)
    }

    @Test("Closing the sheet cancels every run. The export keeps its handle until it has cleaned up")
    func cancelAll() async {
        let session = ExportSession()
        let runs = (0..<4).map { _ in endless() }
        session.chapterThumbnailTask = runs[0]
        session.chapterAITask = runs[1]
        session.vdspChaptersTask = runs[2]
        session.chapterPreviewLoadTask = runs[3]
        var cleanedUp = false
        let export = Task {
            await waitForCancel()
            cleanedUp = true
            session.exportTask = nil
        }
        session.exportTask = export
        #expect(session.isExporting)
        session.cancelAllTasks()
        #expect(runs.allSatisfy(\.isCancelled) && export.isCancelled)
        #expect(session.chapterThumbnailTask == nil && session.chapterAITask == nil && session.vdspChaptersTask == nil && session.chapterPreviewLoadTask == nil)
        #expect(!session.isGeneratingChaptersAI && !session.isDetectingVDSPChapters && session.chapterAIProgressText.isEmpty && session.activeChapterPreview == nil)
        #expect(session.isExporting && !cleanedUp)
        await export.value
        #expect(!session.isExporting && cleanedUp)
        session.cancelAllTasks()
        #expect(!session.isExporting)
    }

    /// Waits until the task around it is cancelled.
    private func waitForCancel() async {
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
    }

    @Test("The sheet sees an export start and end, although it cannot observe the task")
    func isExportingIsObserved() {
        final class Count: @unchecked Sendable { var value = 0 }
        let session = ExportSession(), count = Count()
        func watch() { withObservationTracking { _ = session.isExporting } onChange: { count.value += 1 } }
        watch()
        session.exportTask = Task {}
        #expect(count.value == 1 && session.isExporting)
        watch()
        session.exportTask = nil
        #expect(count.value == 2 && !session.isExporting)
    }

    @Test("Export writes the files once the check is done, and says what it wrote")
    func export() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, _, _) = try episode(["Hello there.", "Second line."])
        let session = ExportSession()
        _ = await session.load(from: model)
        session.format = .combined
        session.formatDidChange(to: .combined)
        session.includeASS = false
        session.startExport(in: model)
        #expect(!session.isExporting, "Export waits for the check")
        await session.refreshPreflight()
        await session.refreshGate(in: model)
        await session.refreshQCReport()
        await session.checkDestination()
        #expect(session.preflight?.cueCount == 2 && session.isDestinationWritable && session.canExport(in: model))
        #expect(session.liveExportPlan?.srtTarget?.filename == "Episode 1.srt")
        session.startExport(in: model)
        #expect(session.isExporting && !session.canExport(in: model))
        await session.exportTask?.value
        #expect(!session.isExporting && session.errorMessage == nil && session.lastResult?.exportedCueCount == 2)
        let written = try #require(session.lastResult?.srtURL)
        #expect(try String(contentsOf: written, encoding: .utf8).contains("Second line."))
        #expect(session.lastResult?.assURL == nil && session.muxedResult == nil && session.historySaveWarning == nil)
        await model.teardownAllPlaybackControllers()
    }
}

// MARK: - The sheet over the session

@MainActor
@Suite("22h · Export sheet", .serialized, .onScreen)
struct Milestone22hExportSheetTests {
    @Test("Chapters are renamed, added and deleted in the sheet, also the one whose title is being typed")
    func chapterRows() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-22h-sheet-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Episode 1.mkv")
        try Data([0]).write(to: video)
        let page = try Page(lines: 3, mode: .detailed, video: video)
        defer { page.close() }
        page.show(ExportSheetView(mainUndoManager: page.window.undoManager), size: CGSize(width: 760, height: 4_000))
        // Fonts go into an MKV copy, so this turns the MKV sections on.
        try await page.wait("The fonts are inspected") { page.isEnabled("Collect & Attach Fonts") == true }
        try await page.press("Collect & Attach Fonts") { page.describes("MKV Track Title") || !page.buttons("Attach Fonts (.ttf / .otf)…").isEmpty }
        let help = "Click anywhere on this row to inspect, rename, generate, preview, and mux spoiler-free MKV chapters"
        try await page.press(help) { !page.buttons("Add Chapter").isEmpty }
        func titles() -> [String] {
            page.views(NSTextField.self, in: page.window.contentView).filter { $0.placeholderString == "Chapter title" }.map(\.stringValue)
        }
        let start = titles().count
        try await page.press("Add Chapter") { titles().count == start + 1 }
        try await page.press("Add Chapter") { titles().count == start + 2 }
        let last = "Chapter \(start + 2)"
        let field = try await page.field(last)
        page.window.makeFirstResponder(field)
        try #require(page.editor).insertText("Epilogue", replacementRange: NSRange(location: 0, length: last.count))
        try await page.press("Delete chapter Epilogue") { titles().count == start + 1 }
        try await page.settle()
        #expect(!titles().contains("Epilogue"))
        try await page.press("Delete chapter Chapter \(start + 1)") { titles().count == start }
    }
}
