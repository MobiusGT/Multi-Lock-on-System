import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("20a App Audit Fixes: Stem Cache, Capture Queue, Offline Guard, Auto-Time Busy & Vocal Shootout", .serialized)
@MainActor
struct M20aAppQueueAndShootoutAuditTests {
    private static func makeIsolatedModel(rootDirectory: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: rootDirectory)
    }

    // MARK: - B-13: Stale Stem Invalidation on Track Change & Relink

    @Test("B-13: episodeSound verifies matchesSource and track change/relink deletes stale vocal_isolated stems")
    func staleVocalStemInvalidatedOnTrackChangeAndRelink() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-b13-app-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }

        let job = ExtractionJob(title: "EP01.mkv", sourcePath: "/tmp/ep01_v1.mkv", selectedAudioTrackIndex: 0)
        job.probedAudioTracks = [
            AudioTrackInfo(streamIndex: 1, audioIndex: 0, codecName: "aac", languageCode: "jpn", title: "Japanese", channels: 2),
            AudioTrackInfo(streamIndex: 2, audioIndex: 1, codecName: "aac", languageCode: "eng", title: "English", channels: 2),
        ]
        model.container.mainContext.insert(job)
        try model.container.mainContext.save()

        let audioURL = model.stageCache.stage15AudioURL(for: job.uid, prepareForWrite: true)
        let samples = [Float](repeating: 0.1, count: 1_600)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: samples, right: samples, sampleRate: 16_000, to: audioURL)
        let sourceMarker = audioURL.deletingLastPathComponent().appending(path: "audio.source")
        try AudioTrackExtractor.sourceID(videoPath: job.sourcePath, track: 0)
            .write(to: sourceMarker, atomically: true, encoding: .utf8)

        let vocalDir = model.stageCache.stage15VocalIsolatedDirectory(for: job.uid, create: true)
        let stemURL = vocalDir.appending(path: SubRoformerModelBundle.cachedStemFileName)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(left: samples, right: samples, sampleRate: 48_000, to: stemURL)

        let matched = await model.episodeSound(of: job.uid)
        #expect(matched.cachedWavURL == audioURL)

        // Switching audio track invalidates vocal_isolated and rejects mismatched audio.wav.
        model.selectAudioTrack(1, for: job.uid, manualPin: true)
        #expect(!FileManager.default.fileExists(atPath: vocalDir.path))
        let afterTrackChange = await model.episodeSound(of: job.uid)
        #expect(afterTrackChange.cachedWavURL == nil)

        // Re-seed vocal_isolated and verify relink also deletes stale stems.
        let vocalDir2 = model.stageCache.stage15VocalIsolatedDirectory(for: job.uid, create: true)
        try SubRoformerWaveIO.writeStereoPCM16Atomically(
            left: samples,
            right: samples,
            sampleRate: 48_000,
            to: vocalDir2.appending(path: SubRoformerModelBundle.cachedStemFileName)
        )
        model.commitSingleRelink(target: .job(job.uid), to: URL(fileURLWithPath: "/tmp/ep01_v2.mkv"))
        #expect(!FileManager.default.fileExists(atPath: vocalDir2.path))
        let afterRelink = await model.episodeSound(of: job.uid)
        #expect(afterRelink.cachedWavURL == nil)

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - B-15: Stage 3.5 Pause Stage & Clearing Pause Flag on Run Finish

    @Test("B-15: Pause-after-stage records Stage 3.5 accurately and clears on non-batch run finish")
    func stage35PauseAndClearOnFinish() {
        let controller = CaptureQueuePipelineController()
        let jobID = UUID()

        controller.requestPauseAfterCurrentStage()
        #expect(controller.consumePauseAfterStageIfRequested(completedStage: .stage35TranslationQA, jobUID: jobID))
        #expect(!controller.pauseAfterCurrentStage)
        #expect(controller.pausedAfterStageByJob[jobID] == .stage35TranslationQA)

        // Non-batch single-stage completion clears any lingering pause flag.
        controller.requestPauseAfterCurrentStage()
        controller.finishStage(.stage35TranslationQA, jobUID: jobID, succeeded: false, failed: true, clearPendingPause: true)
        #expect(!controller.pauseAfterCurrentStage)
        #expect(controller.failedStageByJob[jobID] == .stage35TranslationQA)
    }

    // MARK: - B-25: Offline Sample Job Guard

    @Test("B-25: Offline sample jobs are skipped by batch/retry/extraction and never fail with missing source path")
    func offlineSampleJobNeverRunsOrFails() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-b25-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }

        let sample = ExtractionJob(
            title: "Rooftop Signal (Sample)",
            sourcePath: "",
            status: .queued,
            videoCodec: "offline"
        )
        model.container.mainContext.insert(sample)
        try model.container.mainContext.save()
        model.selectedJobUID = sample.uid

        #expect(sample.isOfflineSample)

        model.startBatchQueue()
        await model.waitForBatchCompletion()
        model.startBatchQueue(jobUIDs: [sample.uid], includeCompleted: true)
        await model.waitForBatchCompletion()
        model.resumeBatchQueue()
        await model.waitForBatchCompletion()
        model.resumeJobFromLastCompletedStage(for: sample.uid)
        await model.waitForBatchCompletion()
        model.startExtractionForSelectedJob()
        await model.waitForExtraction()

        #expect(!model.isBatchRunning)
        #expect(!model.isExtracting)
        #expect(sample.status == .queued)
        #expect(sample.lastErrorMessage.isEmpty)

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - B-37: Multi-Episode Resume After Pause

    @Test("B-37: Resuming a paused episode inside a multi-episode batch keeps remaining queued episodes")
    func multiEpisodeResumePreservesRemainingQueuedJobs() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-b37-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }

        let ep1 = ExtractionJob(title: "EP01.mkv", sourcePath: "/tmp/ep01.mkv", status: .queued)
        ep1.queueOrder = 0
        let ep2 = ExtractionJob(title: "EP02.mkv", sourcePath: "/tmp/ep02.mkv", status: .queued)
        ep2.queueOrder = 1
        let ep3 = ExtractionJob(title: "EP03.mkv", sourcePath: "/tmp/ep03.mkv", status: .queued)
        ep3.queueOrder = 2
        let sample = ExtractionJob(title: "Rooftop Signal", sourcePath: "", status: .queued, videoCodec: "offline")
        sample.queueOrder = 3
        for job in [ep1, ep2, ep3, sample] {
            model.container.mainContext.insert(job)
        }
        try model.container.mainContext.save()

        // Multi-episode paused batch includes trailing queued episodes and skips offline sample.
        model.batchJobUIDs = [ep1.uid, ep2.uid, ep3.uid, sample.uid]
        model.capturePipeline.requestPauseAfterCurrentStage()
        _ = model.capturePipeline.consumePauseAfterStageIfRequested(completedStage: .stage1CueDetection, jobUID: ep1.uid)
        #expect(model.resumeQueueJobUIDs(startingAt: ep1.uid) == [ep1.uid, ep2.uid, ep3.uid])

        // Single-episode run only resumes itself.
        model.batchJobUIDs = [ep1.uid]
        #expect(model.resumeQueueJobUIDs(startingAt: ep1.uid) == [ep1.uid])

        // Relaunch-recovered interrupted batch also preserves trailing queued episodes.
        model.batchJobUIDs = []
        model.interruptedBatchJobUIDs = [ep1.uid, ep2.uid, ep3.uid]
        #expect(model.resumeQueueJobUIDs(startingAt: ep1.uid) == [ep1.uid, ep2.uid, ep3.uid])

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - B-38: isJobBusy Includes Active Auto-Time / subReviewTools.activity

    @Test("B-38: isJobBusyForCacheCleanup protects live Auto-Time temp files while subReviewTools.activity is active")
    func jobBusyProtectsLiveAutoTimeFiles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-b38-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }

        let job = ExtractionJob(title: "EP01.mkv", sourcePath: "/tmp/ep01.mkv")
        model.container.mainContext.insert(job)
        try model.container.mainContext.save()

        let layout = ProjectStorageLayout(baseURL: root)
        let jobCacheDir = try layout.cacheDirectory(for: job.uid, create: true)
        let liveTemp = jobCacheDir.appending(path: "autotime_working.tmp")
        try Data(repeating: 9, count: 1_024).write(to: liveTemp)

        #expect(!model.isJobBusyForCacheCleanup(job.uid))

        model.subReviewTools.run(.timingSyllables(line: 1, of: 4), process: {}) {
            try? await Task.sleep(for: .seconds(5))
        }
        #expect(model.subReviewTools.activity != nil)
        #expect(model.isJobBusyForCacheCleanup(job.uid))

        model.capturePipeline.scanOrphans(
            for: job.uid,
            stageStates: [:],
            knownJobUIDs: [job.uid],
            isJobBusy: model.isJobBusyForCacheCleanup(job.uid),
            cache: model.stageCache
        )
        for _ in 0..<40 where model.capturePipeline.isScanningOrphans {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.capturePipeline.totalOrphanCount(for: job.uid) == 0)

        let blockedOutcome = await model.capturePipeline.cleanOrphans(
            for: job.uid,
            stageStates: [:],
            knownJobUIDs: [job.uid],
            isJobBusy: model.isJobBusyForCacheCleanup(job.uid),
            cache: model.stageCache
        )
        #expect(blockedOutcome.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: liveTemp.path))

        model.subReviewTools.stop()
        await model.subReviewTools.finish()
        #expect(!model.isJobBusyForCacheCleanup(job.uid))

        await model.teardownAllPlaybackControllers()
    }

    // MARK: - B-26: VocalShootoutController Run-Token Isolation & Folder Cleanup

    @Test("B-26: Cancelled prior shootout task cannot clobber freshly started run state and old folders are cleaned")
    func vocalShootoutRunTokenIsolationAndFolderCleanup() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-20a-b26-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let shootoutBase = root.appending(path: "shootout", directoryHint: .isDirectory)
        let staleDir = shootoutBase.appending(path: "vocal_stale_old", directoryHint: .isDirectory)
        let run1Dir = shootoutBase.appending(path: "vocal_run1", directoryHint: .isDirectory)
        let run2Dir = shootoutBase.appending(path: "vocal_run2", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: run1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: run2Dir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 64).write(to: staleDir.appending(path: "old.wav"))

        // Pruning removes stale vocal_* folders while keeping the active run folder.
        VocalShootoutController.pruneOldShootoutRunFolders(in: shootoutBase, keeping: run2Dir)
        #expect(!FileManager.default.fileExists(atPath: staleDir.path))
        #expect(!FileManager.default.fileExists(atPath: run1Dir.path))
        #expect(FileManager.default.fileExists(atPath: run2Dir.path))

        let controller = VocalShootoutController()
        let run2Report = VocalShootoutReport(
            rawClipPath: run2Dir.appending(path: "raw_window_48k.wav").path,
            windowStartMs: 0,
            windowEndMs: 30_000,
            durationSeconds: 30.0,
            sampleRate: 48_000,
            entries: []
        )

        // Launch Run 1 which throws CancellationError slightly after being cancelled.
        controller.launchShootoutTask(initialProgressMessage: "Run 1 starting") { onProgress in
            onProgress(0.2, "Run 1 stale progress")
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                // Simulate delayed teardown after Run 2 has already started.
                try? await Task.sleep(for: .milliseconds(30))
                onProgress(0.99, "Run 1 late progress")
                throw CancellationError()
            }
            return (run2Report, nil)
        }
        let token1 = controller.activeRunToken
        try await Task.sleep(for: .milliseconds(10))

        // Immediately start Run 2; Run 1 cancels in parallel and unwinds AFTER Run 2 begins.
        controller.launchShootoutTask(initialProgressMessage: "Run 2 starting") { onProgress in
            onProgress(0.5, "Run 2 working")
            try await Task.sleep(for: .milliseconds(120))
            return (run2Report, run2Dir)
        }
        let token2 = controller.activeRunToken
        #expect(token2 > token1)
        #expect(controller.isRunning)

        // Wait past Run 1's cancellation unwind while Run 2 is still active.
        try await Task.sleep(for: .milliseconds(60))
        #expect(controller.isRunning, "Cancelled Run 1 must never flip isRunning to false during Run 2")
        #expect(controller.progressMessage != "Run 1 late progress")

        // Wait for Run 2 to finish cleanly.
        for _ in 0..<40 where controller.isRunning {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(!controller.isRunning)
        #expect(controller.report == run2Report)
        #expect(controller.activeRunDirectoryURL == run2Dir)

        // Cleanup removes the active shootout folder from disk.
        controller.cleanupRunArtifacts()
        #expect(!FileManager.default.fileExists(atPath: run2Dir.path))
    }
}
