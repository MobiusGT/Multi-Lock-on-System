import AppKit
import CoreMedia
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("17e Colors on a background thread")
struct AdaptiveColorThreadTests {
    /// SwiftUI draws some animations on its own thread and resolves their colors there. A color tied to the main
    /// thread ends the app.
    @Test("An adaptive color resolves off the main thread", arguments: [
        (NSAppearance.Name.aqua, 1.0), (.darkAqua, 0.0),
    ])
    func resolvesOffMainThread(appearance: NSAppearance.Name, red: CGFloat) async throws {
        let color = await MainActor.run { NSColor(Color(light: 0xFF0000, dark: 0x0000FF)) }
        let resolved: CGFloat? = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var value: CGFloat?
                NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                    value = color.usingColorSpace(.sRGB)?.redComponent
                }
                continuation.resume(returning: value)
            }
        }
        #expect(abs(try #require(resolved) - red) < 0.01)
    }
}

@Suite("17c Theater QC window, controls and playback times", .serialized)
@MainActor
final class TheaterQCWindowTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-17c-theater-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let job: ExtractionJob

    init() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        job = ExtractionJob(title: "Episode", sourcePath: "/tmp/offline-episode.mkv")
        container.mainContext.insert(job)
        container.mainContext.insert(SubtitleCue(
            jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000,
            engineAText: "Akari-san, wait!", engineBText: "", editedText: "Akari, wait!"
        ))
        try container.mainContext.save()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    // MARK: - Controls

    @Test("The bars hide 2.5 s after the pointer rests, and any movement brings them back")
    func autoHide() {
        let controls = TheaterQCControls(), start = ContinuousClock.now
        controls.pointerMoved(at: start)
        #expect(controls.hideWhenIdle(at: start + .seconds(1)) == .seconds(1.5))
        #expect(controls.isVisible)
        controls.pointerMoved(at: start + .seconds(2))
        #expect(controls.hideWhenIdle(at: start + .seconds(3)) == .seconds(1.5))
        #expect(controls.hideWhenIdle(at: start + .seconds(4.5)) == nil)
        #expect(!controls.isVisible)
        controls.pointerMoved(at: start + .seconds(9))
        #expect(controls.isVisible)
    }

    @Test("A pointer resting on a bar or on a subtitle band keeps both bars", arguments: [
        TheaterQCControls.Region.bar(.top), .bar(.bottom), .band(.top), .band(.bottom),
    ])
    func hoverKeepsBars(bar: TheaterQCControls.Region) {
        let controls = TheaterQCControls(), start = ContinuousClock.now
        controls.hover(bar, inside: true, at: start)
        #expect(controls.hideWhenIdle(at: start + .seconds(60)) != nil)
        #expect(controls.isVisible)
        controls.hover(bar, inside: false, at: start + .seconds(60))
        #expect(controls.hideWhenIdle(at: start + .seconds(61)) == .seconds(1.5))
        #expect(controls.hideWhenIdle(at: start + .seconds(63)) == nil)
    }

    @Test("An open menu keeps the bars, and the rest starts over when it closes")
    func menuKeepsBars() {
        let controls = TheaterQCControls(), start = ContinuousClock.now
        controls.pointerMoved(at: start)
        controls.menu(isOpen: true, at: start)
        #expect(controls.hideWhenIdle(at: start + .seconds(60)) != nil)
        #expect(controls.isVisible)
        controls.menu(isOpen: false, at: start + .seconds(60))
        #expect(controls.hideWhenIdle(at: start + .seconds(61)) == .seconds(1.5))
        #expect(controls.hideWhenIdle(at: start + .seconds(63)) == nil)
    }

    @Test("The video growing under a still pointer never brings the bars back")
    func stillPointer() {
        let controls = TheaterQCControls(), start = ContinuousClock.now, rest = CGPoint(x: 200, y: 300)
        controls.pointerMoved(to: rest, at: start)
        #expect(controls.hideWhenIdle(at: start + .seconds(3)) == nil)
        controls.pointerMoved(to: rest, at: start + .seconds(4))
        controls.hover(.band(.bottom), inside: true, at: start + .seconds(4))
        #expect(!controls.isVisible)
        controls.pointerMoved(to: CGPoint(x: 201, y: 300), at: start + .seconds(5))
        #expect(controls.isVisible)
    }

    @Test("Pausing, editing or opening the notes brings the bars straight back")
    func mayNotHide() async {
        let controls = TheaterQCControls(), start = ContinuousClock.now
        controls.pointerMoved(at: start)
        #expect(controls.hideWhenIdle(at: start + .seconds(3)) == nil)
        await controls.run(canHide: false)
        #expect(controls.isVisible)
    }

    // MARK: - Pop-out

    private func popOut() async throws {
        model.preparePopOutTheaterQC(scope: .job(job.uid))
        await model.popOutTeardownTask?.value
        model.isPopOutMonitorOpen = true
        #expect(model.popOutMonitorMode == .theaterQC && !model.isTheaterQCEmbedded)
        _ = try #require(model.theaterQC)
        model.theaterQCPlayer.setPreviewState(videoTitle: "episode.mkv")
        await model.audioOwnership.claim(model.theaterQCPlayer)?.value
        model.theaterQCPlayer.play()
    }

    private func expectClosed() async {
        await model.popOutTeardownTask?.value
        await model.theaterQCTeardownTask?.value
        #expect(model.popOutMonitorMode == nil && model.theaterQC == nil && !model.isPopOutMonitorOpen)
        #expect(!model.isTheaterQCEmbedded)
        #expect(!model.theaterQCPlayer.isPlaying && !model.theaterQCPlayer.isFileLoaded)
        #expect(model.theaterQCPlayer.loadedVideoURL == nil && model.audioOwnership.owner == nil)
    }

    @Test("Closing the pop-out frees the player and the sound, and it opens again with Theater QC")
    func popOutClosesAndReopens() async throws {
        for _ in 0..<3 {
            try await popOut()
            model.handlePopOutMonitorWindowClosed()
            await expectClosed()
        }
        // Done and the window's own close can both report. The second one must do nothing.
        try await popOut()
        model.handlePopOutMonitorWindowClosed()
        model.handlePopOutMonitorWindowClosed()
        await expectClosed()
        await model.teardownAllPlaybackControllers()
    }

    @Test("Ending the session from elsewhere leaves no blank Theater QC in the pop-out")
    func sessionEndsUnderPopOut() async throws {
        try await popOut()
        model.closeTheaterQC()
        await model.theaterQCTeardownTask?.value
        #expect(model.popOutMonitorMode == nil && model.isPopOutMonitorOpen)
        try await popOut()
        model.handlePopOutMonitorWindowClosed()
        await expectClosed()
        await model.teardownAllPlaybackControllers()
    }

    @Test("Theater QC counts as embedded only while the main window shows it")
    func embedded() async {
        #expect(!model.isTheaterQCEmbedded)
        model.openTheaterQC(scope: .job(job.uid))
        #expect(model.isTheaterQCEmbedded)
        model.closeTheaterQC()
        #expect(!model.isTheaterQCEmbedded)
        await model.theaterQCTeardownTask?.value
    }

    // MARK: - Playback times

    /// Every player's leaf views read `ticks(every:)`. They appear before the video does.
    @Test("A view that subscribes before the video opens gets times, seeks and the next video", .timeLimit(.minutes(1)),
          .enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
    func ticksSurviveOpeningAndReopening() async throws {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let clip = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: clip) }
        let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=gray:s=160x96:r=24:d=4", "-c:v", "ffv1", clip.path,
        ])
        try #require(output.status == 0, "\(output.detail)")

        let player = PsychoFramePlayerController(audioOutputEnabled: false)
        let latest = LatestTime()
        let view = Task {
            for await time in player.clock.ticks(every: .milliseconds(20)) { latest.seconds = time.seconds }
            latest.ended = true
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(latest.seconds == nil && !latest.ended)

        for _ in 0..<2 {
            try await player.engine.open(.file(clip))
            for target in [1.0, 3.0, 0.5] {
                try await player.engine.seek(CMTime(seconds: target, preferredTimescale: 600))
                for _ in 0..<200 where abs((latest.seconds ?? -1) - target) > 0.05 { try await Task.sleep(for: .milliseconds(10)) }
                #expect(abs((latest.seconds ?? -1) - target) <= 0.05)
            }
            await player.teardown()
            #expect(!latest.ended)
        }
        view.cancel()
        await view.value
        #expect(latest.ended)
    }

    private final class LatestTime {
        var seconds: Double?
        var ended = false
    }

    // MARK: - Source badge

    @Test("The source match reads what OCR found, not the edited text, and skips AI Drafts")
    func sourceMatch() async throws {
        await model.refreshHonorificsSourceMatch(for: job.uid)
        #expect(model.honorificsSourceMatches[job.uid]?.track == .enm)
        #expect(model.honorificsSourceMatches[job.uid]?.examples == ["Akari-san"])

        let cue = try #require(model.fetchCues(for: job.uid).first)
        cue.engineBText = "Akari, wait!"
        cue.editedText = "Akari-san, wait!"
        await model.refreshHonorificsSourceMatch(for: job.uid)
        #expect(model.honorificsSourceMatches[job.uid]?.track == .eng)

        cue.isNoise = true
        await model.refreshHonorificsSourceMatch(for: job.uid)
        #expect(model.honorificsSourceMatches[job.uid] == nil)
        cue.isNoise = false
        job.isAIDraft = true
        await model.refreshHonorificsSourceMatch(for: job.uid)
        #expect(model.honorificsSourceMatches[job.uid] == nil)
    }
}
