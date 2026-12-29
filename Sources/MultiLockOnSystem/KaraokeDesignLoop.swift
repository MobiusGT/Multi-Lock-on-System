import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 20n-QA2 The design that someone works on, over and over

/// Draws the design of the Karaoke page away from the main thread and keeps it moving. While a slider is dragged there is always one quick
/// film under way and never two. Once the design rests, a sharp one with twice as many pictures takes its place. Until then the last film
/// stays, so nothing flickers.
@MainActor
@Observable
final class KaraokeDesignLoop {
    typealias Renderer = @Sendable (KaraokeBackdropScene, KaraokeBackdropFilm.Quality) async throws -> KaraokeBackdropFilm?

    private(set) var film: KaraokeBackdropFilm?
    private(set) var problem: String?
    /// What `film` shows. Another design is on its way while `wanted` is a different one.
    private(set) var shown: KaraokeBackdropScene?
    @ObservationIgnored private(set) var wanted: KaraokeBackdropScene?
    /// Whether `film` is the sharp one.
    @ObservationIgnored private(set) var isSharp = false
    @ObservationIgnored private let renderer: Renderer
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var sharpening: Task<KaraokeBackdropFilm?, any Error>?
    /// So work that was stopped never ends the one that came after it.
    @ObservationIgnored private var round = 0

    init(renderer: @escaping Renderer = { try await KaraokeBackdropFilm.film($0, quality: $1) }) { self.renderer = renderer }

    /// Every change of the design comes here. The same one twice does nothing.
    func show(_ scene: KaraokeBackdropScene) {
        guard scene != wanted || work == nil && !isSharp else { return }
        wanted = scene
        sharpening?.cancel()
        guard work == nil else { return }
        round += 1
        work = Task { [weak self, round] in
            while await self?.step() == true {}
            if self?.round == round { self?.work = nil }
        }
    }

    /// For a page that is left. The film stays for the way back.
    func stop() {
        work?.cancel()
        sharpening?.cancel()
        work = nil
        round += 1
    }

    /// Draws what is wanted now. False once the sharp film of it is there.
    private func step() async -> Bool {
        guard let scene = wanted, !Task.isCancelled, !(scene == shown && isSharp) else { return false }
        if scene != shown {
            // A few steps of a slider are one film.
            if film != nil, await !rest(40) { return false }
            guard let scene = wanted else { return false }
            do {
                let draft = try await renderer(scene, .draft)
                guard !Task.isCancelled else { return false }
                take(draft, of: scene)
                if draft == nil { return wanted != scene }
            } catch {
                return fail(error, scene)
            }
            return true
        }
        guard let draft = film else { return false }
        guard await rest(160) else { return false }
        guard wanted == scene else { return true }
        let quality = KaraokeBackdropFilm.Quality.sharp(after: draft), task = Task { [renderer] in try await renderer(scene, quality) }
        sharpening = task
        defer { sharpening = nil }
        do {
            let sharp = try await task.value
            guard !Task.isCancelled else { return false }
            if wanted == scene, let sharp { (film, isSharp) = (sharp, true) }
            return wanted != scene
        } catch {
            // Another change came, or the quick film stays.
            if wanted == scene { isSharp = true }
            return wanted != scene && !Task.isCancelled
        }
    }

    private func take(_ film: KaraokeBackdropFilm?, of scene: KaraokeBackdropScene) {
        (self.film, shown, isSharp, problem) = (film, scene, film == nil, film == nil ? "This line has no text to show." : nil)
    }

    private func fail(_ error: any Error, _ scene: KaraokeBackdropScene) -> Bool {
        guard !Task.isCancelled else { return false }
        (film, shown, isSharp, problem) = (nil, scene, true, error.localizedDescription)
        return wanted != scene
    }

    private func rest(_ ms: Int) async -> Bool {
        do { try await Task.sleep(for: .milliseconds(ms)) } catch { return false }
        return true
    }
}

/// The loop on its dark backdrop. Only the picture follows the clock.
/// 20n-QA3: supports 1x–8x pinch/scroll zoom, click-drag pan, clipped rendering, and conditional Reset.
struct KaraokeDesignLoopView: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(AppModel.self) private var model
    let loop: KaraokeDesignLoop
    @Binding var playbackLine: Int?

    private var followsVideo: Bool {
        if case .song = loop.shown { return model.karaokePreviewPlayer.isPlaying }
        return false
    }
    var resetID: AnyHashable? = nil
    @State private var isStopped: Bool?
    @State private var stoppedAt: Date?
    @State private var zoom = VideoZoom()

    private nonisolated struct ViewportSize: Equatable, Sendable {
        let width: Int
        let height: Int

        init(_ size: CGSize) {
            width = Int(size.width.rounded())
            height = Int(size.height.rounded())
        }

        var isEmpty: Bool { width <= 0 || height <= 0 }
    }

    private var isPlaying: Bool { !(isStopped ?? reducesMotion) }

    var body: some View {
        ZStack {
            Surface.videoCanvas
            if let film = loop.film {
                KaraokeFilmPicture(film: film, followsVideo: followsVideo, playbackLine: $playbackLine, isPlaying: isPlaying, stoppedAt: stoppedAt, transform: zoom.transform)
                VideoZoomSurface(zoom: zoom)
            } else if let problem = loop.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(KitInk.scrimText)
                    .padding(Space.lg)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Surface.hairline) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Design Preview")
        .accessibilityValue(followsVideo ? "Following Video" : isPlaying ? "Playing" : "Paused")
        .accessibilityZoomAction { zoom.magnify(by: $0.direction == .zoomIn ? VideoZoom.step : 1 / VideoZoom.step) }
        .overlay(alignment: .topTrailing) {
            if loop.film != nil { VideoZoomReset(zoom: zoom) }
        }
        .overlay(alignment: .bottomTrailing) {
            Button(isPlaying ? "Pause Preview" : "Play Preview", systemImage: isPlaying ? "pause.fill" : "play.fill") {
                stoppedAt = isPlaying ? .now : nil
                isStopped = isPlaying
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(KitInk.scrimText)
            .padding(Space.sm)
            .disabled(loop.film == nil || followsVideo)
            .help(followsVideo ? "Following video playback" : isPlaying ? "Stop the design preview" : "Play your design over and over")
        }
        .onGeometryChange(for: ViewportSize.self) { ViewportSize($0.size) } action: { oldSize, newSize in
            if !oldSize.isEmpty, oldSize != newSize { zoom.reset() }
        }
        .onChange(of: resetID) { zoom.reset() }
        .onDisappear { zoom.reset() }
    }
}

private struct KaraokeFilmPicture: View {
    @Environment(AppModel.self) private var model
    let film: KaraokeBackdropFilm
    let followsVideo: Bool
    @Binding var playbackLine: Int?
    let isPlaying: Bool
    /// Nil shows the picture at rest while nothing plays.
    let stoppedAt: Date?
    let transform: ViewportTransform

    var body: some View {
        if followsVideo {
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
                let seconds = model.karaokePreviewPlayer.clock.currentTime.seconds
                let ms = seconds.isFinite ? Int(seconds * 1_000) : film.filmStartMs
                let active = model.karaokeDocument?.lines.first { $0.startMs <= ms && ms < $0.endMs && !$0.syllables.isEmpty }
                picture(at: film.playbackPlace(atMs: ms))
                    .onChange(of: active?.index, initial: true) { _, index in
                        if let index, playbackLine != index { playbackLine = index }
                    }
            }
            .onDisappear { playbackLine = nil }
        } else {
            TimelineView(.animation(minimumInterval: Double(film.frameMs) / 1_000, paused: !isPlaying)) { context in
                picture(at: isPlaying ? film.place(at: context.date) : stoppedAt.map(film.place) ?? film.restPlace)
            }
        }
    }

    private func picture(at place: Int) -> some View {
        Canvas { context, size in
            guard film.frames.indices.contains(place) else { return }
            let frame = film.frames[place]
            guard let image = frame.image else { return }
            var drawContext = context
            if transform != .identity {
                drawContext.translateBy(x: size.width / 2 + transform.pan.x, y: size.height / 2 + transform.pan.y)
                drawContext.scaleBy(x: transform.zoom, y: transform.zoom)
                drawContext.translateBy(x: -size.width / 2, y: -size.height / 2)
            }
            drawContext.draw(Image(decorative: image, scale: 1).interpolation(.high), in: film.rect(of: frame.place, in: size))
        }
    }
}

extension KaraokeBackdropFilm {
    nonisolated func place(at date: Date) -> Int { place(atMs: Int(date.timeIntervalSinceReferenceDate * 1_000)) }
}
