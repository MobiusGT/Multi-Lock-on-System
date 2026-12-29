import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite(.serialized)
struct Milestone22fAppTests {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "mls-22f-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test @MainActor func clearingJobOrDismissingSheetCancelsOnlyItsOwnEstimate() async throws {
        let state = ForeignReferenceUIState()
        let job = UUID()
        for dismiss in [false, true] {
            state.pendingSyncProbeWarning = PendingForeignSyncProbeWarning(
                jobUID: job, jobTitle: "Test", probeResult: .init(probedCount: 10, visibleTextCount: 1),
                currentOffsetMs: 0, forceRerun: false, allowOverwriteImportedLines: false
            )
            state.startOffsetEstimate(for: job) { _ in
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            } onRecommendation: { _ in Issue.record("Cancelled estimate changed the offset") }
            let task = try #require(state.offsetEstimateTask)
            state.clear(jobUID: UUID())
            #expect(state.isEstimatingOffset)
            #expect(state.offsetEstimateProcessBox != nil)
            if dismiss { state.pendingSyncProbeWarning = nil } else { state.clear(jobUID: job) }
            await task.value
            #expect(task.isCancelled)
            #expect(!state.isEstimatingOffset)
            #expect(state.offsetEstimateTask == nil)
            #expect(state.offsetEstimateProcessBox == nil)
            #expect(state.offsetEstimateProgress == nil)
            #expect(state.offsetEstimateMessage == nil)
            #expect(state.offsetEstimateJobUID == nil)
        }
    }

    @Test @MainActor func unclearEstimatePreservesTypedValue() async throws {
        let state = ForeignReferenceUIState()
        var value = -125
        state.startOffsetEstimate(for: UUID()) { _ in
            ForeignReferenceGuideEngine.selectBestOffset(
                candidates: [], currentOffsetMs: value, baseline: .init(probedCount: 6, visibleTextCount: 1)
            )
        } onRecommendation: { value = $0 }
        await state.offsetEstimateTask?.value
        #expect(value == -125)
        #expect(!state.isEstimatingOffset)
        #expect(state.offsetEstimateMessage == "No clear offset found within ±15 s — try Windowed Scan")
    }

    @Test func emptyNoiseAndNearbyRepeatsAreRejectedInBothDirections() {
        func accept(_ text: String, noise: Bool = false, start: Int = 0, end: Int = 400) -> Bool {
            Stage1Runner.acceptsGapRead(
                text: text, isNoise: noise, startMs: 1_000, endMs: 1_500,
                neighbors: [.init(index: 1, startMs: start, endMs: end, rawText: "That’s it")]
            )
        }
        #expect(!accept("\n  "))
        #expect(!accept("grain", noise: true))
        #expect(!accept("THAT'S   it"))
        #expect(!accept("that's it", start: 2_100, end: 2_500))
        #expect(accept("that's it", end: 399))
        #expect(accept("Next line"))
    }

    @Test(.enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil))
    func gapRescueSavesOnlyVisibleDialogueAndFinalizesMetadataOnce() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "gaps.mkv")
        let frames = 144
        _ = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            try HardsubFixture.write(
                to: video, frames: frames, lines: [.init("Check the signal", 48..<72)],
                pan: 0, codec: HardsubFixture.h264MKV
            )
        }.value
        let track = ForeignReferenceTrack(
            fileName: "guide.srt", format: .srt, offsetMs: 0, videoWidth: 640, videoHeight: 480,
            dialogue: (0..<5).map { index in
                ForeignReferenceDialogueCue(
                    index: index, startMs: index * 1_000 + 100, endMs: index * 1_000 + 900,
                    text: "Line \(index)", actor: "Lee", isItalic: true
                )
            }, signs: [], romajiKaraoke: [], isLatinScript: true, contentDigest: "test"
        )
        let config = track.defaultConfig(filePath: "guide.srt", mode: .offMetadataOnly)
        let request = Stage1RunRequest(
            jobUID: UUID(), videoPath: video.path, codedWidth: 640, codedHeight: 480,
            sampleAspectRatio: "1:1", frameRate: HardsubFixture.fps, durationSeconds: Double(frames) / HardsubFixture.fps,
            preset: ShowPresetSnapshot(
                sourceLanguage: "eng", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone,
                exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: []
            ),
            engines: EngineConfiguration(), ffmpegPath: try #require(HardsubFixture.ffmpeg), cacheRootDirectory: root,
            stage1Fingerprint: "pending-foreign-rescue", foreignReferenceConfig: config
        )
        let existing = [0, 1, 4].map { index in
            CachedStage1Cue(index: index + 1, startMs: index * 1_000, endMs: index * 1_000 + 950, rawText: "Known")
        }
        let cache = StageCacheManager(rootDirectory: root)
        try cache.saveStage1Cues(existing, fingerprint: request.stage1Fingerprint, jobUID: request.jobUID)
        let discovery = Stage1RunOutcome(cues: existing, scannedFrames: 20, usedCache: false, wasCancelled: false)
        let interrupted = Task {
            try await Stage1Runner.finalizeForeignScan(
                discovery, request: request, track: track, config: config, fingerprint: "complete",
                processBox: ActiveProcessBox()
            ) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        await #expect(throws: CancellationError.self) { try await interrupted.value }
        #expect(cache.loadStage1Cues(jobUID: request.jobUID) == nil)
        try cache.saveStage1Cues(existing, fingerprint: request.stage1Fingerprint, jobUID: request.jobUID)
        let outcome = try await Stage1Runner.finalizeForeignScan(
            discovery,
            request: request, track: track, config: config, fingerprint: "complete", processBox: ActiveProcessBox()
        ) { _ in }
        let cues = outcome.cues
        try #require(cues.count == 4)
        #expect(cues.map(\.index) == [1, 2, 3, 4])
        #expect(cues.map(\.startMs) == [0, 1_000, 2_100, 4_000])
        #expect(cues[3].id == existing[2].id)
        #expect(CueClusterer.textSimilarity(cues[2].rawText, "Check the signal") >= 0.8)
        #expect(cues[2].speakerLabel == "Lee" && cues[2].isItalic)
        #expect(cues[2].foreignReferenceText == "Line 2")
        #expect(cues[2].cropFilename == "gap_0001.png")
        let names = try FileManager.default.contentsOfDirectory(atPath: cache.stage1CropsDirectory(for: request.jobUID).path)
        #expect(names == ["gap_0001.png"])
        #expect(cache.loadStage1Cues(jobUID: request.jobUID) == cues)
        #expect(cache.loadManifest(for: request.jobUID).record(for: .stage1CueDetection)?.fingerprint == "complete")
        var duplicate = existing
        duplicate[1].rawText = cues[2].rawText
        let unchanged = try await Stage1Runner.rescueForeignGapCues(
            request: request, track: track, discoveredCues: duplicate, processBox: ActiveProcessBox()
        )
        #expect(unchanged == duplicate)
    }

    @Test(.enabled(if: HardsubFixture.ffmpeg != nil && HardsubFixture.ffprobe != nil))
    @MainActor func sheetEstimateRemainsADraftUntilAdjustOffset() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "shift.mkv")
        let frames = 120
        _ = try await Task.detached(executorPreference: MediaScanExecutor.shared) {
            try HardsubFixture.write(
                to: video, frames: frames, lines: [.init("Ready to begin", 64..<88)],
                pan: 0, codec: HardsubFixture.h264MKV
            )
        }.value
        let file = root.appending(path: "guide.srt")
        try "1\n00:00:00,500 --> 00:00:01,300\nPrêts à commencer.\n".write(to: file, atomically: true, encoding: .utf8)
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(url: root.appending(path: "test.store"))
        )
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
        let preset = ShowPreset(name: "Offset", sourceLanguage: "jpn")
        let job = ExtractionJob(
            title: "Probe", sourcePath: video.path, status: .queued, presetUID: preset.uid, presetName: preset.name,
            durationSeconds: Double(frames) / HardsubFixture.fps, videoWidth: 640, videoHeight: 480, frameRate: HardsubFixture.fps
        )
        job.enableStage2VLM = false
        job.enableAudioCrossCheck = false
        container.mainContext.insert(preset)
        container.mainContext.insert(job)
        try container.mainContext.save()
        model.selectedJobUID = job.uid
        await model.dependencies.probeAll()
        await model.attachForeignReferenceSubtitle(url: file, to: job.uid, offsetMs: 250).value
        model.updateForeignReferenceMode(.exactTimingOverlay, for: job.uid)
        model.startStage1Extraction(for: job.uid, forceRerun: true)
        await model.waitForExtraction()
        let state = model.capturePipeline.foreignReference
        let warning = try #require(state.pendingSyncProbeWarning)
        _ = ForeignSyncProbeWarningSheet(warning: warning)
        var draft: Int?
        model.estimateForeignOffset(for: job.uid, currentOffsetMs: 500) { draft = $0 }
        await state.offsetEstimateTask?.value
        let estimate = try #require(draft, "\(state.offsetEstimateMessage ?? "No result")")
        #expect((1_750...2_750).contains(estimate))
        #expect(state.offsetEstimateMessage?.contains("1 of 1") == true)
        #expect(state.pendingSyncProbeWarning == warning)
        #expect(job.foreignReferenceConfig?.offsetMs == 250)
        #expect(!model.isExtracting)
        model.resolveSyncProbeAdjustOffset(estimate)
        await model.waitForExtraction()
        #expect(state.pendingSyncProbeWarning == nil)
        #expect(state.offsetEstimateMessage == nil)
        #expect(job.foreignReferenceConfig?.offsetMs == estimate)
        #expect(job.status == .completed)
        #expect(model.fetchCues(for: job.uid).count == 1)

        model.updateForeignReferenceOffset(250, for: job.uid)
        model.estimateForeignOffset(for: job.uid, currentOffsetMs: 500)
        let cancelled = try #require(state.offsetEstimateTask)
        model.selectedJobUID = nil
        await cancelled.value
        #expect(cancelled.isCancelled)
        #expect(job.foreignReferenceConfig?.offsetMs == 250)
        #expect(state.offsetEstimateMessage == nil)

        model.selectedJobUID = job.uid
        model.estimateForeignOffset(for: job.uid, currentOffsetMs: 500)
        await state.offsetEstimateTask?.value
        #expect(job.foreignReferenceConfig?.offsetMs == estimate)
        #expect(!model.isExtracting)
    }
}
