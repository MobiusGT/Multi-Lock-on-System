import CoreGraphics
import CoreText
import Foundation
import MultiLockOnSystemKit
import os
import SwiftData
import Testing
@testable import MultiLockOnSystem

struct Stage1WatchdogTests {
    private struct Clock {
        var now = SuspendingClock.now
        mutating func advance(_ seconds: Int) { now += .seconds(seconds) }
    }

    @Test func fastAndAccurateColdStartsHaveSeparateDeadlines() {
        var clock = Clock()
        var timer = Stage1Watchdog(now: clock.now)
        clock.advance(31)
        timer.observe(.message, now: clock.now)
        #expect(!timer.expired(now: clock.now))
        timer.observe(.progress, now: clock.now)
        #expect(timer.deadline == clock.now + .seconds(30))
        clock.advance(5)
        timer.observe(.accurateStartup, now: clock.now)
        clock.advance(31)
        #expect(!timer.expired(now: clock.now))
        timer.observe(.progress, now: clock.now)
        clock.advance(29)
        timer.observe(.accurateStartup, now: clock.now)
        #expect(!timer.expired(now: clock.now))
        clock.advance(1)
        #expect(timer.expired(now: clock.now))
        // Only progress shows that a late scan is alive.
        timer.observe(.message, now: clock.now)
        timer.observe(.accurateStartup, now: clock.now)
        #expect(timer.expired(now: clock.now))
        timer.observe(.progress, now: clock.now)
        #expect(timer.deadline == clock.now + .seconds(30))
    }

    @Test(arguments: [false, true])
    func startupIsBounded(accurate: Bool) {
        var clock = Clock()
        var timer = Stage1Watchdog(now: clock.now)
        if accurate {
            timer.observe(.progress, now: clock.now)
            timer.observe(.accurateStartup, now: clock.now)
        }
        clock.advance(119)
        timer.observe(accurate ? .accurateStartup : .message, now: clock.now)
        #expect(!timer.expired(now: clock.now))
        clock.advance(1)
        #expect(timer.expired(now: clock.now))
    }

    @Test func steadyStateAndCancellation() {
        var clock = Clock()
        var timer = Stage1Watchdog(now: clock.now, usesVision: false)
        #expect(timer.deadline == clock.now + .seconds(30))
        clock.advance(20)
        timer.observe(.progress, now: clock.now)
        clock.advance(29)
        #expect(!timer.expired(now: clock.now))
        clock.advance(1)
        #expect(timer.expired(now: clock.now))
        timer.cancel()
        timer.observe(.progress, now: clock.now)
        #expect(timer.deadline == nil && !timer.expired(now: clock.now))
    }

    @Test @MainActor
    func stopImmediatelyCancelsSleepingWatchdogAndExtraction() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "watchdog-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        model.isExtracting = true
        let extraction = Task<Void, Never> { try? await Task.sleep(for: .seconds(120)) }
        model.extractionTask = extraction
        model.startScanWatchdog(token: model.extractionRunToken, usesVision: true)
        let timer = try #require(model.scanWatchdog)
        await Task.yield()
        model.stopExtraction()
        #expect(timer.isCancelled && extraction.isCancelled)
        #expect(model.scanTimeout == nil && model.scanWatchdog == nil && !model.isExtracting)
        await timer.value
        await extraction.value
        #expect(model.extractionErrorMessage == nil)
        await model.teardownAllPlaybackControllers()
    }

    @Test func modelReloadGetsOneMoreStartup() {
        var clock = Clock()
        var timer = Stage1Watchdog(now: clock.now)
        timer.observe(.progress, now: clock.now)
        timer.observe(.modelReload, now: clock.now)
        clock.advance(119)
        #expect(!timer.expired(now: clock.now))
        timer.observe(.progress, now: clock.now)
        timer.observe(.modelReload, now: clock.now)
        clock.advance(30)
        #expect(timer.expired(now: clock.now))
    }

    // MARK: - Live timer

    @MainActor private func withRunningModel(_ body: (AppModel, UInt64) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "watchdog-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        model.scanTimeLimits = .init(startup: .milliseconds(200), steady: .milliseconds(200))
        model.isExtracting = true
        let extraction = Task<Void, Never> { try? await Task.sleep(for: .seconds(120)) }
        model.extractionTask = extraction
        model.startScanWatchdog(token: model.extractionRunToken, usesVision: true)
        try await body(model, model.extractionRunToken)
        model.stopExtraction()
        #expect(extraction.isCancelled)
        await model.teardownAllPlaybackControllers()
    }

    @Test("Work in several phases outlives the deadline many times over") @MainActor
    func activePhasesNeverTrip() async throws {
        try await withRunningModel { model, token in
            for step in 1...30 {
                let phase = ["Scanning frames…", "Refining boundaries…", "Reading cue…"][(step - 1) / 10]
                model.receiveScanProgress(
                    Stage1ProgressUpdate(scannedFrames: step, totalFrames: 30, message: phase), token: token
                )
                #expect(model.isExtracting && model.extractionProgressText == phase)
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(model.extractionErrorMessage == nil)
        }
    }

    @Test("Progress held up by a busy main thread still counts") @MainActor
    func busyMainThreadDoesNotTrip() async throws {
        try await withRunningModel { model, token in
            for step in 1...3 {
                let report = Task.detached {
                    try? await Task.sleep(for: .milliseconds(40))
                    await model.receiveScanProgress(
                        Stage1ProgressUpdate(scannedFrames: step, totalFrames: 3, message: "Scanning frames…"), token: token
                    )
                }
                usleep(300_000)
                await report.value
                #expect(model.isExtracting && model.extractionErrorMessage == nil)
            }
        }
    }

    @Test("A scan that goes silent is stopped with an error") @MainActor
    func trueStallTrips() async throws {
        try await withRunningModel { model, token in
            model.receiveScanProgress(Stage1ProgressUpdate(scannedFrames: 1, totalFrames: 2, message: "Scanning frames…"), token: token)
            let timer = try #require(model.scanWatchdog)
            await timer.value
            #expect(!model.isExtracting)
            #expect(model.extractionErrorMessage?.contains("without scan progress") == true)
        }
    }
}

/// Runs the real Stage 1 with an ffmpeg stand-in, so slow, noisy and hung decoders can be told apart.
@Suite("Stage 1 with a difficult decoder", .enabled(if: HardsubFixture.ffmpeg != nil), .timeLimit(.minutes(1)), .visionModelsReady)
struct Stage1DecoderTests {
    private final class Updates: Sendable {
        private let all = OSAllocatedUnfairLock<[(time: ContinuousClock.Instant, message: String)]>(initialState: [])
        func add(_ update: Stage1ProgressUpdate) { all.withLock { $0.append((.now, update.message)) } }
        var messages: [String] { all.withLock { $0.map(\.message) } }
        var longestGap: Duration {
            all.withLock { all in zip(all, all.dropFirst()).map { $1.time - $0.time }.max() ?? .zero }
        }
    }

    /// Writes a shell script that takes the place of ffmpeg.
    private func withDecoder(_ script: String, _ body: (_ ffmpeg: URL, _ root: URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "decoder-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "ffmpeg")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try await body(url, root)
    }

    private func request(
        _ ffmpeg: URL, video: URL, root: URL, seconds: Double, engine: Stage1Engine = .appleVision, skipsOpening: Bool = false
    ) -> Stage1RunRequest {
        var engines = EngineConfiguration()
        engines.stage1Engine = engine
        engines.stage1TypesetSweepEnabled = false
        var preset = ShowPresetSnapshot(
            sourceLanguage: "eng", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone,
            exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: []
        )
        preset.skipOPEDChaptersInOCR = skipsOpening
        return Stage1RunRequest(
            jobUID: UUID(), videoPath: video.path, codedWidth: 640, codedHeight: 480, sampleAspectRatio: "1:1",
            frameRate: HardsubFixture.fps, durationSeconds: seconds, preset: preset, engines: engines, ffmpegPath: ffmpeg.path,
            cacheRootDirectory: root, stage1Fingerprint: "test",
            probedChapters: skipsOpening ? [MediaChapter(id: 1, title: "Opening", startMs: 0, endMs: 90_000)] : []
        )
    }

    @Test("Half a megabyte of warnings from every ffmpeg call does not block the scan")
    func warningsDoNotDeadlock() async throws {
        let ffmpeg = try #require(HardsubFixture.ffmpeg)
        try await withDecoder("/usr/bin/head -c 524288 /dev/zero >&2\nexec '\(ffmpeg)' \"$@\"") { decoder, root in
            let clip = root.appending(path: "clip.avi"), updates = Updates()
            _ = try HardsubFixture.write(
                to: clip, frames: 120, lines: [.init("We have to hurry", 24..<96)], pan: 0, codec: HardsubFixture.xvidAVI
            )
            let outcome = try await Stage1Runner.run(
                request: request(decoder, video: clip, root: root, seconds: 5), processBox: ActiveProcessBox(), onProgress: updates.add
            )
            #expect(outcome.cues.map(\.rawText) == ["We have to hurry"])
            for phase in ["Scanning frames…", "Refining boundaries…", "Reading cue"] {
                #expect(updates.messages.contains { $0.hasPrefix(phase) }, "\(phase) is missing")
            }
        }
    }

    @Test("Decoding a skipped opening still shows progress")
    func skippedChaptersReport() async throws {
        // Four seconds of frames, one every 0.1 s, none of which are read.
        let size = FFmpegStage1Pipeline.outputDimensions(for: .defaultBottomZone, codedWidth: 640, codedHeight: 480)
        let script = "for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do /usr/bin/head -c \(size.width * size.height * 4) /dev/zero; sleep 0.1; done"
        try await withDecoder(script) { decoder, root in
            let updates = Updates()
            let outcome = try await Stage1Runner.run(
                request: request(decoder, video: decoder, root: root, seconds: 4, skipsOpening: true),
                processBox: ActiveProcessBox(), onProgress: updates.add
            )
            #expect(outcome.cues.isEmpty)
            #expect(updates.messages.count >= 10)
            #expect(updates.longestGap < .seconds(1))
        }
    }

    @Test("Cancel ends a scan whose decoder hangs")
    func cancelEndsHungDecoder() async throws {
        try await withDecoder("exec /bin/sleep 60") { decoder, root in
            let box = ActiveProcessBox(), updates = Updates()
            let run = Task { [request = request(decoder, video: decoder, root: root, seconds: 1_440)] in
                try await Stage1Runner.run(request: request, processBox: box, onProgress: updates.add)
            }
            try await Task.sleep(for: .milliseconds(300))
            #expect(!updates.messages.contains { $0.hasPrefix("Reading") })
            let start = ContinuousClock.now
            run.cancel()
            box.terminateAndClear()
            #expect(try await run.value.wasCancelled)
            #expect(ContinuousClock.now - start < .seconds(2))
        }
    }

    @Test("Waiting for a permit suspends, keeps the limit and ends when canceled")
    func permits() async throws {
        let permits = AsyncPermits(2), running = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<40 {
                group.addTask {
                    try? await permits.withPermit {
                        running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                        usleep(2_000)
                        running.withLock { $0.now -= 1 }
                    }
                }
            }
        }
        #expect(running.withLock { $0.most } <= 2 && running.withLock { $0.now } == 0)

        let single = AsyncPermits(1), release = DispatchSemaphore(value: 0)
        let holder = Task.detached(executorPreference: MediaScanExecutor.shared) { try await single.withPermit { release.wait() } }
        try await Task.sleep(for: .milliseconds(50))
        let waiter = Task { try await single.withPermit {} }
        try await Task.sleep(for: .milliseconds(50))
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        release.signal()
        try await holder.value
        try await single.withPermit {}
    }
}

/// Lets macOS compile the text models of Vision before the first test of a suite, so the time limit of a test covers the scan and
/// nothing else. macOS removes those models when the disk is nearly full, every few minutes, and an app cannot keep them. Two of
/// them take about 25 seconds each on an M1 Pro.
struct VisionModelsReadyTrait: SuiteTrait, TestScoping {
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        let image = try #require(Self.image("We have to hurry"))
        // It blocks a thread for all of that time. When it fails, the tests say what is wrong.
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let reading = try? Stage1Runner.recognizeText(in: image, sourceLanguage: "eng", isCancelled: { false })
                if reading == nil { print("Vision has no text model ready") }
                done.resume()
            }
        }
        try await function()
    }

    private static func image(_ text: String) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: 640, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 120))
        let line = NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 40, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ])
        context.textPosition = CGPoint(x: 80, y: 45)
        CTLineDraw(CTLineCreateWithAttributedString(line), context)
        return context.makeImage()
    }
}

extension Trait where Self == VisionModelsReadyTrait {
    static var visionModelsReady: Self { Self() }
}
