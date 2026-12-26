import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("19p App Wiring: Capture Pipeline Controller & Vocal Shootout Controller", .serialized)
@MainActor
struct V130AppWiringTests {
    private static func makeIsolatedModel(rootDirectory: URL) throws -> AppModel {
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: rootDirectory)
    }

    @Test("CaptureQueuePipelineController tracks EWMA ETA, Pause-After-Stage boundary, and Orphan Cleanup")
    func capturePipelineControllerLifecycle() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-19p-app-ctrl-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = CaptureQueuePipelineController()
        let jobID = UUID()

        controller.beginStage(.stage1CueDetection, jobUID: jobID, now: 10.0)
        #expect(controller.formattedETA == "Estimating…")

        controller.observeProgress(0.25)
        #expect(controller.currentETASeconds == nil)
        controller.observeProgress(0.50, completion: CueCompletion(modelID: "vision", completed: 2, total: 4, seconds: 2))
        let eta = try #require(controller.currentETASeconds)
        #expect(abs(eta - 4.0) < 0.5)

        // Pause After Current Stage triggers cleanly on stage boundary.
        controller.requestPauseAfterCurrentStage()
        #expect(controller.pauseAfterCurrentStage)
        let didPause = controller.consumePauseAfterStageIfRequested(completedStage: .stage1CueDetection, jobUID: jobID)
        #expect(didPause)
        #expect(!controller.pauseAfterCurrentStage)
        #expect(controller.pausedAfterStageByJob[jobID] == .stage1CueDetection)

        // Orphan detection + cleanup via controller.
        let cache = StageCacheManager(rootDirectory: root)
        let layout = ProjectStorageLayout(baseURL: root)
        let jobDir = try layout.cacheDirectory(for: jobID, create: true)
        try Data(repeating: 5, count: 2048).write(to: jobDir.appending(path: "leftover.tmp"))

        controller.scanOrphans(for: jobID, stageStates: [:], knownJobUIDs: [jobID], isJobBusy: false, cache: cache)
        // Wait briefly for BackgroundIO scan to publish.
        for _ in 0..<40 where controller.isScanningOrphans {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.totalOrphanCount(for: jobID) == 1)

        let outcome = await controller.cleanOrphans(for: jobID, stageStates: [:], knownJobUIDs: [jobID], cache: cache)
        #expect(outcome.removedCount == 1 && outcome.freedBytes >= 2048)
        #expect(controller.totalOrphanCount(for: jobID) == 0)
        #expect(controller.lastCleanupNotice?.contains("Cleaned 1 orphan") == true)
    }

    @Test("VocalShootoutController orders selected candidates including Core ML SubRoformer + optional De-Reverb")
    func vocalShootoutCandidateOrdering() throws {
        let controller = VocalShootoutController()
        #expect(controller.selectedModels.contains(.kimVocal2))
        #expect(controller.selectedModels.contains(.fourStems))

        controller.applyDereverb = true
        let candidates = controller.orderedSelectedCandidates
        #expect(candidates.count == 2)
        #expect(candidates.allSatisfy { $0.dereverbModel == .bsRoformer })
        #expect(candidates.contains { $0.isNativeCoreML && $0.runtimeBadge == "Core ML + MLX" })

        controller.toggleModel(.idolAndDuet)
        #expect(controller.orderedSelectedCandidates.count == 3)
    }

    @Test("AppModel opens 30-second Vocal Separation Shootout sheet cleanly")
    func appModelOpensVocalShootoutSheet() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mls-19p-app-sheet-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = try Self.makeIsolatedModel(rootDirectory: root)
        defer {
            Task { @MainActor in await model.teardownAllPlaybackControllers() }
        }
        let job = ExtractionJob(title: "OP_01.mkv", sourcePath: "/tmp/op01.mkv")
        model.container.mainContext.insert(job)
        try model.container.mainContext.save()

        model.openVocalShootout(jobUID: job.uid, defaultStartMs: 15_000)
        if case .vocalShootout(let req) = model.workspaceSheet {
            #expect(req.jobUID == job.uid)
            #expect(req.title == "OP_01.mkv")
            #expect(req.defaultStartMs == 15_000)
        } else {
            Issue.record("Expected workspaceSheet to be .vocalShootout")
        }
        await model.teardownAllPlaybackControllers()
    }
}
