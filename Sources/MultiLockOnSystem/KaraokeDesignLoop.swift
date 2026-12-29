import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 20n-QA2 The design that someone works on, over and over

/// Draws the design of the Karaoke page away from the main thread and keeps it moving. While a slider is dragged there is always one quick
/// film under way and never two. Once the design rests, a sharp one with twice as many pictures takes its place. Until then the last film
/// stays, so nothing flickers. 22a: films that were shown a moment ago are at hand, and while the video plays so is the one of the next line.
@MainActor
@Observable
final class KaraokeDesignLoop {
    /// The last value is the focus of a film of the same scene, if there is one.
    typealias Renderer = @Sendable (KaraokeBackdropScene, KaraokeBackdropFilm.Quality, CGRect?) async throws -> KaraokeBackdropFilm?

    private(set) var film: KaraokeBackdropFilm?
    private(set) var problem: String?
    /// What `film` shows. Another design is on its way while `wanted` is a different one.
    private(set) var shown: KaraokeBackdropScene?
    @ObservationIgnored private(set) var wanted: KaraokeBackdropScene?
    /// 22a: how wide `film` was allowed to be. 0 for a quick one, and `settled` when nothing sharper comes.
    @ObservationIgnored private var detail = 0
    @ObservationIgnored private(set) var viewportPixelWidth: Int?
    @ObservationIgnored private(set) var isZoomed = false
    @ObservationIgnored private(set) var shelf = KaraokeFilmShelf()
    @ObservationIgnored private let renderer: Renderer
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var sharpening: Task<KaraokeBackdropFilm?, any Error>?
    /// 22b: the wait before a sharp film. Another design ends it at once.
    @ObservationIgnored private var resting: Task<Void, any Error>?
    /// 22a: the scene that comes after `wanted` on the video.
    @ObservationIgnored private var ahead: KaraokeBackdropScene?
    @ObservationIgnored private var warming: (scene: KaraokeBackdropScene, task: Task<KaraokeBackdropFilm?, Never>)?
    /// So work that was stopped never ends the one that came after it.
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var isStopped = false

    private static let settled = Int.max

    init(renderer: @escaping Renderer = { try await KaraokeBackdropFilm.film($0, quality: $1, knownFocus: $2) }) { self.renderer = renderer }

    /// For films that need no focus.
    convenience init(renderer: @escaping @Sendable (KaraokeBackdropScene, KaraokeBackdropFilm.Quality) async throws -> KaraokeBackdropFilm?) {
        self.init { scene, quality, _ in try await renderer(scene, quality) }
    }

    /// Whether `film` is as sharp as the view can show it.
    var isSharp: Bool { detail >= sharpest }

    private var sharpest: Int {
        film.map { KaraokeBackdropFilm.Quality.ceiling(for: $0, viewportPixelWidth: isZoomed ? nil : viewportPixelWidth) } ?? 1
    }

    /// Every change of the design comes here. The same one twice does nothing.
    func show(_ scene: KaraokeBackdropScene) {
        isStopped = false
        guard scene != wanted || work == nil && !isSharp else { return }
        if scene != wanted {
            // What comes next belongs to the design of before. The film of this very scene may be under way, though.
            ahead = nil
            if let warming, warming.scene != scene { warming.task.cancel() }
            resting?.cancel()
        }
        wanted = scene
        sharpening?.cancel()
        if scene != shown, let kept = shelf.take(scene) { (film, shown, detail, problem) = (kept.film, scene, kept.detail, nil) }
        start()
    }

    /// 22a: how large the preview is on the screen, and whether someone looks closer. A film that is too small for it gets sharper.
    func look(viewportPixelWidth: Int?, isZoomed: Bool) {
        guard (viewportPixelWidth, isZoomed) != (self.viewportPixelWidth, self.isZoomed) else { return }
        let looksCloser = isZoomed && !self.isZoomed
        (self.viewportPixelWidth, self.isZoomed) = (viewportPixelWidth, isZoomed)
        // The one under way is not for this size.
        if looksCloser { sharpening?.cancel() }
        if !isStopped, film != nil { start() }
    }

    /// 22a: quietly draws the scene that the video reaches next. Nil when the video does not play.
    func prewarm(_ scene: KaraokeBackdropScene?) {
        guard scene != ahead else { return }
        ahead = scene
        // The line that just came into view still waits for its film.
        if let warming, warming.scene != scene, warming.scene != wanted { warming.task.cancel() }
        warmAhead()
    }

    /// For a page that is left. The film stays for the way back.
    func stop() {
        isStopped = true
        work?.cancel()
        sharpening?.cancel()
        warming?.task.cancel()
        (work, ahead) = (nil, nil)
        round += 1
    }

    private func start() {
        guard work == nil, let wanted, !(wanted == shown && isSharp) else { return }
        round += 1
        work = Task { [weak self, round] in
            while await self?.step() == true {}
            if self?.round == round { self?.work = nil }
        }
    }

    /// Draws what is wanted now. False once the sharp film of it is there.
    private func step() async -> Bool {
        guard let scene = wanted, !Task.isCancelled, !(scene == shown && isSharp) else { return false }
        return scene == shown ? await sharpen(scene) : await draft()
    }

    private func draft() async -> Bool {
        // A few steps of a slider are one film.
        if film != nil, await !rest(40) { return false }
        guard let scene = wanted else { return false }
        guard scene != shown else { return true }
        do {
            var draft: KaraokeBackdropFilm?
            if let warming, warming.scene == scene { draft = await warming.task.value }
            if draft == nil {
                guard !Task.isCancelled else { return false }
                guard wanted == scene else { return true }
                draft = try await renderer(scene, .draft, nil)
            }
            guard !Task.isCancelled else { return false }
            if let draft { shelf.keep(draft, of: scene, detail: 0) }
            // Someone went back to a film that was at hand.
            guard wanted != shown else { return true }
            (film, shown, detail, problem) = (draft, scene, draft == nil ? Self.settled : 0, draft == nil ? "This line has no text to show." : nil)
            warmAhead()
        } catch {
            guard !Task.isCancelled else { return false }
            guard wanted != shown else { return true }
            (film, shown, detail, problem) = (nil, scene, Self.settled, error.localizedDescription)
        }
        return true
    }

    private func sharpen(_ scene: KaraokeBackdropScene) async -> Bool {
        // Also while a divider is dragged.
        var width = 0
        repeat {
            width = sharpest
            let pause = Task { try await Task.sleep(for: .milliseconds(160)) }
            resting = pause
            let rested = await withTaskCancellationHandler { await pause.result } onCancel: { pause.cancel() }
            guard !Task.isCancelled else { return false }
            resting = nil
            // Someone who comes back to this design meanwhile waits for it once more.
            guard case .success = rested else { return true }
        } while wanted == scene && width != sharpest
        guard wanted == scene, shown == scene, !isSharp, let film else { return true }
        let quality = KaraokeBackdropFilm.Quality.sharp(after: film, viewportPixelWidth: isZoomed ? nil : viewportPixelWidth)
        // There is no room in memory for a larger one.
        if detail > 0, quality.width <= film.width {
            detail = width
            shelf.keep(film, of: scene, detail: width)
            return true
        }
        let task = Task { [renderer] in try await renderer(scene, quality, film.focus) }
        sharpening = task
        defer { sharpening = nil }
        do {
            let sharp = try await task.value
            guard !Task.isCancelled else { return false }
            if let sharp { shelf.keep(sharp, of: scene, detail: width) }
            if shown == scene { (self.film, detail) = (sharp ?? film, sharp == nil ? Self.settled : width) }
        } catch {
            guard !Task.isCancelled else { return false }
            // Another change came, or the quick film stays.
            if !task.isCancelled, shown == scene { detail = Self.settled }
        }
        return true
    }

    /// One film at a time, once the one in view is there. What it draws waits on the shelf.
    private func warmAhead() {
        guard let ahead, !isStopped, film != nil, shown == wanted, ahead != wanted, !shelf.has(ahead) else { return }
        if let warming, warming.scene == ahead, !warming.task.isCancelled { return }
        let before = warming?.task
        let task = Task(priority: .utility) { [weak self, renderer] () -> KaraokeBackdropFilm? in
            _ = await before?.value
            guard !Task.isCancelled else { return nil }
            let film = try? await renderer(ahead, .draft, nil)
            guard !Task.isCancelled else { return nil }
            self?.warmed(film, of: ahead)
            return film
        }
        warming = (ahead, task)
    }

    private func warmed(_ film: KaraokeBackdropFilm?, of scene: KaraokeBackdropScene) {
        if warming?.scene == scene { warming = nil }
        guard let film else { return }
        shelf.keep(film, of: scene, detail: 0)
        // The video was faster, and the line is in view already.
        if wanted == scene, shown != scene {
            (self.film, shown, detail, problem) = (film, scene, 0, nil)
            warmAhead()
        }
    }

    private func rest(_ ms: Int) async -> Bool {
        do { try await Task.sleep(for: .milliseconds(ms)) } catch { return false }
        return true
    }
}

/// 22a: the last few films, so a line or a preset that someone comes back to is there at once.
nonisolated struct KaraokeFilmShelf: Sendable {
    struct Entry: Sendable {
        let scene: KaraokeBackdropScene
        let film: KaraokeBackdropFilm
        /// How wide the film was allowed to be. 0 for a quick one.
        let detail: Int
        let bytes: Int
    }

    static let maxFilms = 8
    static let maxBytes = 96 * 1_024 * 1_024
    /// The last one was used last.
    private(set) var entries: [Entry] = []

    var bytes: Int { entries.reduce(0) { $0 + $1.bytes } }

    func has(_ scene: KaraokeBackdropScene) -> Bool { entries.contains { $0.scene == scene } }

    mutating func take(_ scene: KaraokeBackdropScene) -> Entry? {
        guard let place = entries.lastIndex(where: { $0.scene == scene }) else { return nil }
        let entry = entries.remove(at: place)
        entries.append(entry)
        return entry
    }

    /// A quick film never takes the place of a sharp one.
    mutating func keep(_ film: KaraokeBackdropFilm, of scene: KaraokeBackdropScene, detail: Int) {
        if let known = take(scene) {
            guard detail >= known.detail else { return }
            entries.removeLast()
        }
        entries.append(Entry(scene: scene, film: film, detail: detail, bytes: film.bytes))
        // One film that is larger than all the room stays alone.
        while entries.count > Self.maxFilms || entries.count > 1 && bytes > Self.maxBytes { entries.removeFirst() }
    }
}

/// The loop on its dark backdrop. Only the picture follows the clock.
/// 20n-QA3: supports 1x–8x pinch/scroll zoom, click-drag pan, clipped rendering, and conditional Reset.
struct KaraokeDesignLoopView: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.displayScale) private var displayScale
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
    /// 22a: from here on a film for the size of the view looks soft.
    private var isZoomed: Bool { zoom.scale > 1.05 }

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
            loop.look(viewportPixelWidth: newSize.isEmpty ? nil : Int((CGFloat(newSize.width) * displayScale).rounded()), isZoomed: isZoomed)
        }
        .onChange(of: isZoomed) { loop.look(viewportPixelWidth: loop.viewportPixelWidth, isZoomed: isZoomed) }
        // The window went to another display.
        .onChange(of: displayScale) { old, new in
            loop.look(viewportPixelWidth: loop.viewportPixelWidth.map { Int((Double($0) * new / max(1, old)).rounded()) }, isZoomed: isZoomed)
        }
        .onChange(of: resetID) { zoom.reset() }
        .onDisappear {
            zoom.reset()
            loop.look(viewportPixelWidth: loop.viewportPixelWidth, isZoomed: false)
        }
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
