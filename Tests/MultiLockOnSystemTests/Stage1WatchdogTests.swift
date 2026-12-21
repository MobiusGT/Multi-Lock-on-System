import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

struct Stage1WatchdogTests {
    private struct Clock {
        var now = ContinuousClock.now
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
        timer.observe(.progress, now: clock.now)
        #expect(timer.expired(now: clock.now))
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
}
