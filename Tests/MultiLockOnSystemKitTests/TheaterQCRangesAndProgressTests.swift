import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("12-20a-2 Theater QC 5-Mode Ranges & Persisted Viewing Progress")
struct TheaterQCRangesAndProgressTests {
    private static func makeTempDir(label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mls-theater-qc-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 5-Mode Playlist Builder

    @Test("TheaterQCReviewPlaylistBuilder clamps pre/post-roll, merges ranges within 2,000 ms, and covers all 5 modes")
    func allFiveReviewModesAndRangeMerging() throws {
        let cue1ID = UUID()
        let cue2ID = UUID()
        let cue3ID = UUID()
        let cue4ID = UUID()

        let baseline = [
            CheckpointCueSnapshot(id: cue1ID, index: 1, startMs: 500, endMs: 2_500, text: "Opening line"),
            CheckpointCueSnapshot(id: cue2ID, index: 2, startMs: 6_500, endMs: 8_500, text: "Unchanged line"),
            CheckpointCueSnapshot(id: cue3ID, index: 3, startMs: 20_000, endMs: 22_000, text: "Timing target"),
            CheckpointCueSnapshot(id: cue4ID, index: 4, startMs: 48_000, endMs: 49_500, text: "Styled sign", zone: .top),
        ]

        // Current cues:
        // - cue1 text changed (near 0 ms -> pre-roll clamps to 0)
        // - cue2 unchanged
        // - cue3 timing shifted +500 ms
        // - cue4 added override tag (near 50,000 ms duration -> post-roll clamps to 50,000)
        let current = [
            CheckpointCueSnapshot(id: cue1ID, index: 1, startMs: 500, endMs: 2_500, text: "Opening line revised"),
            CheckpointCueSnapshot(id: cue2ID, index: 2, startMs: 6_500, endMs: 8_500, text: "Unchanged line"),
            CheckpointCueSnapshot(id: cue3ID, index: 3, startMs: 20_500, endMs: 22_500, text: "Timing target"),
            CheckpointCueSnapshot(id: cue4ID, index: 4, startMs: 48_000, endMs: 49_500, text: #"{\fad(200,200)}Styled sign"#, zone: .top),
        ]

        let videoDurationMs = 50_000

        // 1. Entire Episode
        let entire = TheaterQCReviewPlaylistBuilder.build(
            TheaterQCReviewPlaylistInput(mode: .entireEpisode, currentCues: current, videoDurationMs: videoDurationMs)
        )
        #expect(entire.ranges.count == 1)
        #expect(entire.ranges[0].startMs == 0)
        #expect(entire.ranges[0].endMs == 50_000)

        // 2. Changed Cues Only (diffing against a Verified MKV EpisodeExportRecord)
        let verifiedRecord = EpisodeExportRecord(
            format: .mkv,
            destinationPaths: ["/tmp/ep01.muxed.mkv"],
            subtitleRevision: EpisodeExportRecord.computeSubtitleRevision(cues: baseline),
            cuesSnapshot: baseline,
            verificationStatus: .verified
        )
        let effective = EpisodeExportRecordStore.resolveEffectiveRecord(from: [verifiedRecord])
        let changed = TheaterQCReviewPlaylistBuilder.build(
            TheaterQCReviewPlaylistInput(
                mode: .changedCuesOnly,
                currentCues: current,
                baselineCues: effective?.cuesSnapshot,
                baselineLabel: "Last Verified Master",
                videoDurationMs: videoDurationMs
            )
        )
        #expect(changed.ranges.count == 3)
        // Cue 1 clamped at 0: max(0, 500 - 1500) = 0, end = 2500 + 1500 = 4000
        #expect(changed.ranges[0].startMs == 0)
        #expect(changed.ranges[0].endMs == 4_000)
        // Cue 3: 20500 - 1500 = 19000, 22500 + 1500 = 24000
        #expect(changed.ranges[1].startMs == 19_000)
        #expect(changed.ranges[1].endMs == 24_000)
        // Cue 4 clamped at duration: 48000 - 1500 = 46500, min(50000, 49500 + 1500) = 50000
        #expect(changed.ranges[2].startMs == 46_500)
        #expect(changed.ranges[2].endMs == 50_000)

        // 3. Unresolved Issues (open QC notes + flagged cues, merging ranges within <= 2,000 ms)
        let openNote = TheaterQCNote(timestampMs: 7_000, cueID: cue2ID, category: .typo, note: "Fix word", isResolved: false)
        let resolvedNote = TheaterQCNote(timestampMs: 21_000, cueID: cue3ID, category: .timing, note: "Done", isResolved: true)
        let unresolved = TheaterQCReviewPlaylistBuilder.build(
            TheaterQCReviewPlaylistInput(
                mode: .unresolvedIssues,
                currentCues: current,
                openNotes: [openNote, resolvedNote],
                flaggedCueIDs: [cue1ID],
                videoDurationMs: videoDurationMs
            )
        )
        // cue1 expanded: [0, 4000]; cue2 expanded: [5000, 10000]; gap = 1000 ms <= 2000 ms -> MERGED into [0, 10000]!
        #expect(unresolved.ranges.count == 1)
        #expect(unresolved.ranges[0].startMs == 0)
        #expect(unresolved.ranges[0].endMs == 10_000)
        #expect(Set(unresolved.ranges[0].cueIDs) == Set([cue1ID, cue2ID]))

        // 4. Timing Changes Only
        let timingOnly = TheaterQCReviewPlaylistBuilder.build(
            TheaterQCReviewPlaylistInput(
                mode: .timingChangesOnly,
                currentCues: current,
                baselineCues: baseline,
                videoDurationMs: videoDurationMs
            )
        )
        #expect(timingOnly.ranges.count == 1)
        #expect(timingOnly.ranges[0].cueIDs == [cue3ID])

        // 5. Typography Changes (override tag change on cue4 + style profile change on .top role)
        let baseProfile = ShowPresetASSStyleProfile.mlsDefault()
        var modifiedProfile = baseProfile
        modifiedProfile[.top].fontSize = 60
        let typography = TheaterQCReviewPlaylistBuilder.build(
            TheaterQCReviewPlaylistInput(
                mode: .typographyChanges,
                currentCues: current,
                baselineCues: baseline,
                baselineStyleProfile: baseProfile,
                currentStyleProfile: modifiedProfile,
                videoDurationMs: videoDurationMs
            )
        )
        #expect(typography.ranges.count == 1)
        #expect(typography.ranges[0].cueIDs == [cue4ID])
    }

    // MARK: - Persisted Viewing Progress & Confinement

    @Test("TheaterQCViewingProgress persists atomically in Projects/<id>/theater_qc/, rejects symlinks, and survives clearJobCache")
    func viewingProgressPersistenceConfinementAndCacheSurvival() throws {
        let root = try Self.makeTempDir(label: "progress")
        defer { try? FileManager.default.removeItem(at: root) }

        let jobUID = UUID()
        let store = TheaterQCNoteStore.forJob(jobUID, rootDirectory: root)

        var progress = TheaterQCViewingProgress()
        progress.recordPlayback(from: 0, to: 30_000, videoDurationMs: 100_000, nowMs: 1000)
        progress.recordPlayback(from: 30_500, to: 60_000, videoDurationMs: 100_000, nowMs: 2000)
        // Adjacent segments within 1,000 ms coalesce cleanly.
        #expect(progress.watchedSegments.count == 1)
        #expect(progress.watchedSegments[0] == TheaterWatchedSegment(startMs: 0, endMs: 60_000))
        #expect(abs(progress.watchedFraction - 0.60) < 0.001)
        #expect(!progress.hasCompletedFullViewing)

        try store.saveViewingProgress(progress)

        // Verify file lives inside Projects/<id>/theater_qc/ with 0o600 permissions.
        #expect(store.viewingProgressURL.path.contains("/Projects/\(jobUID.uuidString)/theater_qc/viewing_progress.json"))
        let attrs = try FileManager.default.attributesOfItem(atPath: store.viewingProgressURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let loaded = try store.loadViewingProgress()
        #expect(loaded == progress)

        // Survives StageCacheManager.clearJobCache!
        let cache = StageCacheManager(rootDirectory: root)
        let cacheDir = try ProjectStorageLayout(baseURL: root).cacheDirectory(for: jobUID, create: true)
        try Data("disposable".utf8).write(to: cacheDir.appendingPathComponent("temp.bin"))
        cache.clearJobCache(jobUID: jobUID)
        #expect(!FileManager.default.fileExists(atPath: cacheDir.path))
        #expect(try store.loadViewingProgress() == progress)

        // Reaching >= 95% marks full viewing completed.
        progress.recordPlayback(from: 60_000, to: 96_000, videoDurationMs: 100_000, nowMs: 3000)
        #expect(progress.hasCompletedFullViewing)
        try store.saveViewingProgress(progress)
        #expect(try store.loadViewingProgress()?.hasCompletedFullViewing == true)

        // Symlink confinement: replacing viewing_progress.json with a symlink MUST throw.
        let outsideFile = root.appendingPathComponent("outside.json")
        try Data("{}".utf8).write(to: outsideFile)
        try FileManager.default.removeItem(at: store.viewingProgressURL)
        try FileManager.default.createSymbolicLink(at: store.viewingProgressURL, withDestinationURL: outsideFile)
        #expect(throws: TheaterQCNoteStoreError.unsafeNotesFile) {
            _ = try store.loadViewingProgress()
        }
        #expect(throws: TheaterQCNoteStoreError.unsafeNotesFile) {
            try store.saveViewingProgress(progress)
        }
    }

    // MARK: - Season Progress Matrix Readiness Distinction

    @Test("The Season Progress Matrix and the release report never say what was watched, and keep Verified and Outdated")
    func seasonReportsHideViewing() throws {
        let cachedStages: [PipelineStage: StageCacheState] = [
            .stage1CueDetection: .cached,
            .stage15AudioSTT: .cached,
            .stage2VisionOCR: .cached,
            .stage25Enrichment: .cached,
        ]

        let unwatchedInput = EpisodeProgressInput(
            episodeTitle: "E01",
            phase: .completed,
            stageStates: cachedStages,
            cueCount: 100,
            reviewableCueCount: 100,
            flaggedCueCount: 0,
            openTheaterQCNotes: 0,
            hasCompletedFullViewing: false,
            watchedFraction: 0.42
        )
        let unwatchedRow = SeasonProgressMatrixEngine.evaluate(unwatchedInput)
        #expect(unwatchedRow.theaterQC.state == .done)
        #expect(unwatchedRow.theaterQC.isSatisfied)
        #expect(!unwatchedRow.hasCompletedTheaterViewing)
        #expect(unwatchedRow.theaterQC.detail == "No open QC notes.")

        var watchedInput = unwatchedInput
        watchedInput.hasCompletedFullViewing = true
        watchedInput.watchedFraction = 0.98
        let watchedRow = SeasonProgressMatrixEngine.evaluate(watchedInput)
        #expect(watchedRow.theaterQC.state == .done)
        #expect(watchedRow.theaterQC.isSatisfied)
        #expect(watchedRow.hasCompletedTheaterViewing)
        #expect(watchedRow.theaterQC == unwatchedRow.theaterQC)

        // Every stage of the notes, watched or not, with a master that is verified, outdated or not there yet.
        let verified = EpisodeExportRecord(
            format: .mkv, destinationPaths: ["/tmp/E01.mkv"], subtitleRevision: 7, verificationStatus: .verified
        )
        var inputs: [EpisodeProgressInput] = []
        for (isWatched, fraction) in [(false, 0), (false, 0.42), (true, 0.98)] {
            for (open, resolved) in [(0, 0), (0, 3), (2, 1)] {
                for revision in [nil, 7, 8] as [Int?] {
                    var input = EpisodeProgressInput(
                        episodeTitle: "E\(inputs.count + 1)", phase: .completed, stageStates: cachedStages, cueCount: 100,
                        openTheaterQCNotes: open, resolvedTheaterQCNotes: resolved,
                        hasCompletedFullViewing: isWatched, watchedFraction: fraction
                    )
                    if let revision { (input.latestExportRecord, input.currentSubtitleRevision) = (verified, revision) }
                    inputs.append(input)
                }
            }
        }
        inputs.append(EpisodeProgressInput(episodeTitle: "Queued", hasCompletedFullViewing: true, watchedFraction: 1))
        let summary = SeasonProgressMatrixEngine.evaluate(inputs: inputs)
        #expect(Set(summary.rows.map(\.exportReadiness)).isSuperset(of: [.verified, .outdated]))
        #expect(summary.rows.contains { $0.theaterQC.detail == "All 3 QC notes resolved." })

        let report = SeasonReleaseReportGenerator.buildReport(
            seasonTitle: "Sample Show", from: summary,
            effectiveRecordsByJob: Dictionary(uniqueKeysWithValues: summary.rows.map { ($0.jobID, verified) })
        )
        let markdown = SeasonReleaseReportGenerator.renderMarkdown(report)
        let json = String(decoding: try SeasonReleaseReportGenerator.renderJSONData(report), as: UTF8.self)
        #expect(markdown.contains("Verified") && markdown.contains("Outdated"))
        let cells = summary.rows.flatMap { $0.cells.map(\.helpText) + [$0.nextAction.title, $0.nextAction.detail] }
        for text in cells + [markdown, json] {
            #expect(!text.localizedCaseInsensitiveContains("watched") && !text.localizedCaseInsensitiveContains("viewing"), "\(text)")
        }
    }
}
