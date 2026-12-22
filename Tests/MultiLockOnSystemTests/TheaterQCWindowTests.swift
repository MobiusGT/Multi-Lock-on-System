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

    /// A test window is never key, which is when AppKit once turned the label white.
    @Test("The speed control keeps the accent while another window has the keyboard",
          arguments: [1.0, 1.5], [NSAppearance.Name.aqua, .darkAqua])
    func speedKeepsAccent(speed: Double, look: NSAppearance.Name) async throws {
        let player = PsychoFramePlayerController(audioOutputEnabled: false)
        player.setPreviewState(videoTitle: "episode.mkv")
        await player.setSpeed(speed).value
        #expect(player.selectedSpeed == speed)

        // The swatch shows what the accent looks like when it is drawn this way.
        let host = NSHostingView(
            rootView: HStack(spacing: 0) {
                (speed == 1 ? Palette.accentText : Palette.accent).frame(width: Space.lg)
                TheaterQCSpeedMenu(player: player).padding(Space.sm)
            }
            .background(.black)
            .environment(\.colorScheme, .dark)
        )
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: look)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(!window.isKeyWindow)

        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        func rgb(_ x: Int, _ y: Int) -> SIMD3<Double> {
            let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            return color.map { [$0.redComponent, $0.greenComponent, $0.blueComponent] } ?? .zero
        }
        let swatch = Int(Space.lg) * image.pixelsWide / Int(host.bounds.width)
        let accent = rgb(swatch / 2, image.pixelsHigh / 2)
        try #require(accent.max() - accent.min() > 0.3, "the swatch has no color")
        var accented = 0, white = 0
        for x in (swatch + 1)..<image.pixelsWide {
            for y in 0..<image.pixelsHigh {
                let pixel = rgb(x, y), distance = pixel - accent
                if (distance * distance).sum() < 0.01 { accented += 1 }
                if pixel.min() > 0.8 { white += 1 }
            }
        }
        // At 1× the label itself has the accent. At any other speed it is white on a solid accent.
        let share = Double(accented) / Double((image.pixelsWide - swatch) * image.pixelsHigh)
        #expect(speed == 1 ? accented > 100 && white == 0 : share > 0.3, "\(accented) accent and \(white) white pixels, share \(share)")
        await player.teardown()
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

    @Test("Arrow keys move 5 s per press, also in a quick row, and never leave the episode. Comma and period move one frame.",
          .timeLimit(.minutes(1)), .enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
    func arrowAndFrameKeys() async throws {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let clip = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: clip) }
        let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=160x96:r=25:d=22", "-c:v", "ffv1", clip.path,
        ])
        try #require(output.status == 0, "\(output.detail)")
        job.sourcePath = clip.path
        model.openTheaterQC(scope: .job(job.uid))
        let player = model.theaterQCPlayer
        for _ in 0..<400 where !player.isFileLoaded || player.isLoadingMedia { try await Task.sleep(for: .milliseconds(10)) }
        try #require(player.isFileLoaded)

        func press(_ code: UInt16, _ key: String = "", _ flags: NSEvent.ModifierFlags = [], times: Int = 1) throws {
            for _ in 0..<times {
                switch TheaterQCKey(code: code, key: key, flags: flags, isEditingText: false) {
                case .jump(let ms): model.jumpTheaterQC(byMs: ms)
                case .step(let frames): model.stepTheaterQC(frames: frames)
                case let other: Issue.record("\(code) \(key) is \(String(describing: other))")
                }
            }
        }
        func lands(at ms: Int, _ comment: Comment, within slack: Int = 2) async throws {
            for _ in 0..<300 where abs(player.currentPlayheadMs() - ms) > slack { try await Task.sleep(for: .milliseconds(10)) }
            // A late seek must not move it again.
            try await Task.sleep(for: .milliseconds(150))
            #expect(abs(player.currentPlayheadMs() - ms) <= slack, comment)
        }

        player.pause()
        for _ in 0..<200 where player.isPlaying { try await Task.sleep(for: .milliseconds(10)) }
        model.seekTheaterQC(toMs: 2_000)
        try await lands(at: 2_000, "start")
        try press(124)
        try await lands(at: 7_000, "→")
        try press(124, times: 2)
        try await lands(at: 17_000, "→ → in a quick row")
        try press(123)
        try await lands(at: 12_000, "←")
        try press(47, ".")
        try await lands(at: 12_040, "period")
        try press(43, ",")
        try await lands(at: 12_000, "comma")
        try press(124, "", [.option])
        try await lands(at: 12_040, "⌥→")
        try press(123, "", [.option])
        try await lands(at: 12_000, "⌥←")
        try press(123, times: 4)
        try await lands(at: 0, "← past the start")
        try press(124, times: 6)
        try await lands(at: 22_000, "→ past the end", within: 50)
        #expect(!player.isPlaying)
        model.closeTheaterQC()
        await model.theaterQCTeardownTask?.value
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
