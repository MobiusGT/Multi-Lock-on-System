import AppKit
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import Observation
import os
import SwiftUI
import Testing

@MainActor
@Suite("21j Window activity", .serialized, .onScreen)
struct Milestone21jAppTests {
    /// The bar shows what changed at most ten times a second.
    private func wait(_ what: Comment, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !done() {
            try #require(ContinuousClock.now < deadline, what)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func priorityAndIndividualStop() async throws {
        let center = ActivityCenter()
        var stops = 0
        let waiting = center.start("Queued", page: .captureQueue, waiting: "Queued") { stops += 1 }
        let first = center.start("First", page: .karaoke) {}
        let second = center.start("Second", page: .aiDrafts) {}
        let task = second.task { try? await Task.sleep(for: .seconds(30)) }
        try await wait("Waiting work comes last") { center.items.map(\.name) == ["First", "Second", "Queued"] }
        center.stop(second.item.id)
        #expect(task.isCancelled && !first.stopped && !waiting.stopped)
        await task.value
        center.stop(waiting.item.id)
        center.stop(waiting.item.id)
        #expect(stops == 1)
        try await wait("Only the first one is left") { center.items == [first.item] }
        first.finish()
    }

    @Test func queuedEpisodeStopSkipsOnlyThatEpisode() async throws {
        let page = try Page(lines: 1, mode: .compact, episodes: 2)
        defer { page.close() }
        let model = page.model
        let jobs = model.orderedQueueJobs()
        try #require(jobs.count == 2)
        for job in jobs {
            job.sourcePath = URL.temporaryDirectory.appending(path: UUID().uuidString).path
            job.status = .queued
        }
        model.startBatchQueue(jobUIDs: jobs.map(\.uid))
        let queued = try #require(model.activityCenter.batch[jobs[1].uid])
        model.activityCenter.stop(queued.item.id)
        await model.waitForBatchCompletion()
        try await page.wait("Only the missing first source failed") {
            model.activityCenter.items.count == 1 && model.activityCenter.items.first?.failure != nil
        }
        #expect(model.activityCenter.items.first?.jobUID == jobs[0].uid)
        #expect(jobs[0].status == .failed && jobs[1].status == .queued)
        #expect(!model.isBatchRunning && model.activityCenter.batch.isEmpty)
    }

    @Test func localModelHolder() async throws {
        let gate = LocalModelGate()
        let holder = try await gate.enter(kind: WorkerCommand.stage2OCR.activityName)
        let center = ActivityCenter()
        let run = center.start("AI Draft", page: .aiDrafts) {}
        let task = Task {
            try await gate.enter(kind: WorkerCommand.generateAIDraft.activityName) { false } onWait: { reason in
                Task { @MainActor in run.wait(reason) }
            }
        }
        defer { task.cancel() }
        for _ in 0..<100 where center.items.first?.waiting == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(center.items.first?.waiting?.contains("Vision OCR") == true)
        await gate.leave(holder)
        let turn = try await task.value
        await gate.leave(turn)
        #expect(await gate.jobs == 0)
    }

    @Test func etaAndMonotonicProgress() {
        let center = ActivityCenter()
        let run = center.start("Download", page: nil) {}
        run.report(fraction: 0, now: 0)
        run.report(fraction: 0.25, now: 900)
        run.report(fraction: 0.5, now: 901)
        #expect(run.item.eta == nil)
        run.report(fraction: 0.75, now: 902)
        #expect(run.item.eta == 1)
        run.report(fraction: .nan, now: 903)
        run.report(fraction: 0.4, now: 904)
        #expect(run.item.fraction == 0.75)
        run.wait("Waiting")
        #expect(run.item.eta == nil)
        run.wait(nil)
        run.report(fraction: 1.2)
        #expect(run.item.fraction == 1)
    }

    @Test func failureDetailsStayUntilDismissed() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let model = page.model
        page.show(ActivityBar())
        let run = model.activity("Scene Cuts", page: .captureQueue, jobUID: model.selectedJobUID)
        let details = "Video could not be read.\nDecoder diagnostics, line 2."
        run.finish(error: details)
        run.finish()
        try await page.wait("Failure controls") { !page.buttons("Details").isEmpty && !page.buttons("Dismiss").isEmpty }
        let other = model.activity("Other", page: .karaoke)
        try await page.wait("Failure stays in the list") { model.activityCenter.items.count == 2 }
        #expect(model.activityCenter.items.first?.id == other.item.id)
        other.finish()
        try await page.wait("Failure returns to the bar") { model.activityCenter.items.count == 1 }
        let failed = try #require(model.activityCenter.items.first)
        #expect(failed.summary == "Video could not be read." && failed.failure == details)
        model.selectedJobUID = nil
        model.showActivity(failed)
        #expect(model.selectedJobUID == page.cues.first?.jobUID && model.sidebar == .captureQueue)
        try await page.press("Dismiss") { model.activityCenter.items.isEmpty }
    }

    private final class BodyCounter {
        var evaluations = 0
    }

    private struct ReviewPageProbe: View {
        @Environment(AppModel.self) private var model
        let counter: BodyCounter

        var body: some View {
            let _ = counter.evaluations += 1
            if model.sidebar == .sttCompare {
                STTComparePage()
            } else {
                Text("Other page")
            }
        }
    }

    @Test func captureTicksOnlyInvalidateTheBar() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let model = page.model
        let counter = BodyCounter()
        page.show(VStack(spacing: 0) {
            ReviewPageProbe(counter: counter)
            ActivityBar()
        })
        try await page.wait("Review page body") { counter.evaluations > 0 }
        let uid = try #require(model.selectedJobUID)
        let run = model.activity("Vision OCR", page: .captureQueue, jobUID: uid)
        model.activityCenter.extraction = run
        model.capturePipeline.beginStage(.stage2VisionOCR, jobUID: uid)
        let initialCount = counter.evaluations
        let pageChanged = OSAllocatedUnfairLock(initialState: false)
        let barChanged = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = model.activityCenter
            _ = model.sidebar
            _ = model.selectedJobUID
            _ = model.isExtracting
            _ = model.activeRunningStage
            _ = model.capturePipeline.pausedDuringStage
            _ = model.capturePipeline.pauseAfterCurrentStage
            _ = model.subReviewTools.activity
            _ = model.karaokeIsAligning
            _ = model.aiDraftsIsGenerating
            _ = model.relayIsTranslating
        } onChange: { pageChanged.withLock { $0 = true } }
        withObservationTracking {
            _ = model.activityCenter.items
        } onChange: { barChanged.withLock { $0 = true } }
        model.reportExtraction("Loading", fraction: 0.1, completion: nil)
        #expect(run.item.eta == nil)
        model.reportExtraction("Reading", fraction: 0.5, completion: .init(modelID: "A", completed: 2, total: 4, seconds: 4, count: 2))
        model.reportExtraction("Reading", fraction: 0.2, completion: nil)
        try await page.wait("Published cue ETA") { model.activityCenter.items.first?.eta == 4 }
        #expect(model.activityCenter.items.first?.fraction == 0.5)
        #expect(barChanged.withLock { $0 })
        #expect(!pageChanged.withLock { $0 })
        #expect(counter.evaluations == initialCount)
        model.sidebar = .captureQueue
        #expect(pageChanged.withLock { $0 })
        try await page.wait("A real page change invalidates the probe") { counter.evaluations > initialCount }
    }

    @Test func burstCoalescesAndDeliversLastValue() async throws {
        let center = ActivityCenter()
        let run = center.start("Burst", page: .sttCompare) {}
        let start = ContinuousClock.now
        var count = 0
        var last = center.items
        for index in 1...120 {
            run.report("Step \(index)", fraction: Double(index) / 120)
            try await Task.sleep(for: .milliseconds(3))
            if center.items != last {
                last = center.items
                count += 1
                #expect(ContinuousClock.now - start >= .milliseconds(count * 100 - 2))
            }
        }
        try await Task.sleep(for: .milliseconds(130))
        #expect(count > 0 && center.items.first?.fraction == 1)
        #expect(center.items.first?.step == "Step 120")
    }

    @Test func compactKaraokeWithReservedBar() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let model = page.model
        model.sidebar = .karaoke
        model.karaokeLyricsText = "みず"
        model.applyKaraokeDocument(KaraokeDocument(lines: [
            KaraokeLine(index: 0, startMs: 0, endMs: 900, text: "みず", romaji: "mizu", translation: "Water", syllables: [])
        ]), mediaPath: nil)
        model.subReviewTools.animations.gallery.page = .customize
        let size = CGSize(width: 880, height: 560)
        page.show(VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: LayoutMetric.sidebarMax)
                KaraokePage()
            }
            ActivityBar()
        }, size: size)
        try await page.wait("Compact window") { page.window.contentLayoutRect.size == size }
        try await page.selectKaraoke(.style) { !page.buttons("Smooth Sweep").isEmpty }
        try await page.settle()
        let preview = try #require(page.frame(describedAs: "Design Preview"))
        let run = model.activity("Karaoke Alignment", page: .karaoke)
        run.report("Timing syllables", fraction: 0.5, eta: 120)
        try await page.wait("Stop is visible") { !page.buttons("Stop").isEmpty }
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height - LayoutMetric.activityBarHeight)
        #expect(page.frame(describedAs: "Design Preview") == preview && bounds.contains(preview))
        for mode in [KaraokeFillMode.instant, .smoothSweep, .outlineLead] {
            let tile = try #require(page.frames(mode.title).first)
            #expect(bounds.contains(tile) && tile.minY > preview.maxY && tile.height >= LayoutMetric.karaokeOptionPicture.height, "\(tile)")
        }
        try await page.press("Stop") { run.stopped }
    }
}
